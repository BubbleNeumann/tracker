import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';
import 'token_store.dart';
import 'session_lock.dart' if (dart.library.js_interop) 'session_lock_web.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class ApiNetworkException extends ApiException {
  ApiNetworkException() : super('No connection to the Tracker server.');
}

class ApiUnauthorizedException extends ApiException {
  ApiUnauthorizedException()
    : super('Your session has expired.', statusCode: 401);
}

typedef Overview = ({
  List<Project> projects,
  List<Entry> running,
  int? version,
});
typedef Statistics = ({
  StatsSummary summary,
  List<DailyStat> daily,
  List<TagStat> byTag,
});

class ApiClient {
  ApiClient(this._tokens, {http.Client? client})
    : _client = client ?? http.Client();

  final TokenStore _tokens;
  final http.Client _client;
  Future<void> Function()? onUnauthorized;
  Future<void>? _refreshing;
  Duration _clockOffset = Duration.zero;
  DateTime get serverNow => DateTime.now().add(_clockOffset);

  Future<bool> authenticationRequired() async {
    final data = await _request('GET', 'api/auth/status', authenticate: false);
    return data['required'] as bool;
  }

  Future<Map<String, dynamic>> syncSnapshot() async =>
      await _request('GET', 'api/sync') as Map<String, dynamic>;

  Future<Map<String, dynamic>> syncChanges(
    Map<String, dynamic> payload,
  ) async =>
      await _request('POST', 'api/sync', body: payload) as Map<String, dynamic>;

  void close() => _client.close();

  Future<AuthTokens> login(String username, String password) async {
    final data =
        await _request(
              'POST',
              'api/auth/login',
              body: {'username': username, 'password': password},
              authenticate: false,
            )
            as Map<String, dynamic>;
    return AuthTokens.fromJson(data);
  }

  Future<void> logout() async {
    try {
      await _request('POST', 'api/auth/logout');
    } on ApiNetworkException {
      // Local logout still must remove credentials when the server is offline.
    } on ApiUnauthorizedException {
      // The refresh token may already be expired; clearing locally is enough.
    } finally {
      await _tokens.clear();
    }
  }

  Future<List<Project>> projects() async =>
      _list('api/projects', Project.fromJson);

  Future<Overview?> overview({int? since}) async {
    final query = since == null ? '' : '&since=$since';
    final data = await _request('GET', 'api/projects?overview=true$query');
    if (data is List) {
      // Compatibility with a server deployed before overview support.
      return (
        projects: _models(data, Project.fromJson),
        running: await runningTimers(),
        version: null,
      );
    }
    if (data['unchanged'] == true) return null;
    return (
      projects: _models(data['projects'], Project.fromJson),
      running: _models(data['running'], Entry.fromJson),
      version: data['version'] as int,
    );
  }

  Future<void> reorderProjects(List<int> previous, List<int> ordered) async {
    await _request(
      'PUT',
      'api/projects/order',
      body: {'previous': previous, 'ordered': ordered},
    );
  }

  Future<Project> createProject({
    required String name,
    String color = '#7cff2e',
  }) => _object(
    'POST',
    'api/projects',
    Project.fromJson,
    body: {'name': name, 'color': color},
  );

  Future<Project> updateProject(int id, {String? name, String? color}) =>
      _object(
        'PUT',
        'api/projects/$id',
        Project.fromJson,
        body: {'name': ?name, 'color': ?color},
      );

  Future<void> deleteProject(int id) async {
    await _request('DELETE', 'api/projects/$id');
  }

  Future<List<Tag>> tags(int projectId) =>
      _list('api/tags?project_id=$projectId', Tag.fromJson);

  Future<Tag> createTag({required int projectId, required String name}) =>
      _object(
        'POST',
        'api/tags',
        Tag.fromJson,
        body: {'project_id': projectId, 'name': name},
      );

  Future<Tag> updateTag(int id, {String? name, String? color}) => _object(
    'PUT',
    'api/tags/$id',
    Tag.fromJson,
    body: {'name': ?name, 'color': ?color},
  );

  Future<void> deleteTag(int id) async {
    await _request('DELETE', 'api/tags/$id');
  }

  // Request one lookahead record so a local calendar day is never presented
  // with a partial total. A particularly busy day may span several requests.
  Future<({List<Entry> rows, bool more})> history({
    int? projectId,
    Entry? before,
    int minimum = 1,
  }) async {
    final rows = <Entry>[];
    var cursor = before;
    String day(Entry entry) => DateTime.parse(
      entry.startTime,
    ).toLocal().toIso8601String().split('T').first;
    while (true) {
      final query = Uri(
        queryParameters: {
          if (projectId != null) 'project_id': '$projectId',
          if (cursor != null) ...{
            'before': cursor.startTime,
            'before_id': '${cursor.id}',
          },
          'limit': '51',
        },
      ).query;
      final response = await _request('GET', 'api/entries?$query');
      final legacy = response is List;
      final data = legacy ? response : response['entries'] as List;
      final batch = data
          .map((item) => Entry.fromJson(item as Map<String, dynamic>))
          .toList();
      // Older servers ignore the limit and return the full history.
      if (legacy || batch.length != 51) {
        rows.addAll(batch);
        return (rows: rows, more: false);
      }
      if (batch.any((row) => row.id == cursor?.id)) {
        throw ApiException('History changed. Refresh and retry.');
      }
      rows.addAll(batch.take(50));
      cursor = rows.last;
      if (rows.length >= minimum) {
        final nextDay = day(batch.last);
        final boundary = rows.lastIndexWhere((e) => day(e) != nextDay);
        if (boundary >= 0 && boundary + 1 >= minimum) {
          return (rows: rows.sublist(0, boundary + 1), more: true);
        }
      }
    }
  }

  Future<List<Entry>> entries({int? projectId}) => _list(
    projectId == null ? 'api/entries' : 'api/entries?project_id=$projectId',
    Entry.fromJson,
  );

  Future<Entry> createEntry({
    required String title,
    required int projectId,
    required String startTime,
    required String endTime,
    List<String> tags = const [],
  }) => _object(
    'POST',
    'api/entries',
    Entry.fromJson,
    body: {
      'title': title,
      'project_id': projectId,
      'start_time': startTime,
      'end_time': endTime,
      'tags': tags,
    },
  );

  Future<Entry> updateEntry(int id, Map<String, dynamic> changes) =>
      _object('PUT', 'api/entries/$id', Entry.fromJson, body: changes);

  Future<void> deleteEntry(int id) async {
    await _request('DELETE', 'api/entries/$id');
  }

  Future<Entry?> currentTimer(int projectId) async {
    final data = await _request(
      'GET',
      'api/timer/current?project_id=$projectId',
    );
    return data == null ? null : Entry.fromJson(data as Map<String, dynamic>);
  }

  Future<List<Entry>> runningTimers() =>
      _list('api/timer/running', Entry.fromJson);

  Future<Entry> startTimer({
    required String title,
    required int projectId,
    List<String> tags = const [],
  }) => _object(
    'POST',
    'api/timer/start',
    Entry.fromJson,
    body: {'title': title, 'project_id': projectId, 'tags': tags},
  );

  Future<Entry> pauseTimer(int projectId) =>
      _object('POST', 'api/timer/pause?project_id=$projectId', Entry.fromJson);

  Future<Entry> resumeTimer(int projectId) =>
      _object('POST', 'api/timer/resume?project_id=$projectId', Entry.fromJson);

  Future<Entry> stopTimer(int projectId) =>
      _object('POST', 'api/timer/stop?project_id=$projectId', Entry.fromJson);

  Future<Statistics> statistics({int? projectId}) async {
    final data =
        await _request(
              'GET',
              "api/stats?details=true&project_id=${projectId ?? 'all'}",
            )
            as Map<String, dynamic>;
    return (
      summary: StatsSummary.fromJson(data),
      daily: data.containsKey('daily')
          ? _models(data['daily'], DailyStat.fromJson)
          : await dailyStats(projectId: projectId),
      byTag: data.containsKey('by_tag')
          ? _models(data['by_tag'], TagStat.fromJson)
          : await tagStats(projectId: projectId),
    );
  }

  Future<StatsSummary> stats({int? projectId}) => _object(
    'GET',
    'api/stats?project_id=${projectId ?? 'all'}',
    StatsSummary.fromJson,
  );

  Future<List<DailyStat>> dailyStats({int? projectId}) => _list(
    'api/stats/daily?project_id=${projectId ?? 'all'}',
    DailyStat.fromJson,
  );

  Future<List<TagStat>> tagStats({int? projectId}) => _list(
    'api/stats/by-tag?project_id=${projectId ?? 'all'}',
    TagStat.fromJson,
  );

  Future<T> _object<T>(
    String method,
    String path,
    T Function(Map<String, dynamic>) parse, {
    Map<String, dynamic>? body,
  }) async =>
      parse(await _request(method, path, body: body) as Map<String, dynamic>);

  List<T> _models<T>(
    List<dynamic> data,
    T Function(Map<String, dynamic>) parse,
  ) => data.map((item) => parse(item as Map<String, dynamic>)).toList();

  Future<List<T>> _list<T>(
    String path,
    T Function(Map<String, dynamic>) parse,
  ) async {
    final data = await _request('GET', path) as List<dynamic>;
    return _models(data, parse);
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool authenticate = true,
    bool retryAfterRefresh = true,
  }) async {
    final headers = {'Content-Type': 'application/json'};
    if (authenticate) {
      final tokens = await _tokens.read();
      if (tokens != null) {
        headers['Authorization'] = 'Bearer ${tokens.accessToken}';
      }
    }

    late http.Response response;
    try {
      response = await _client
          .send(
            http.Request(method, AppConfig.endpoint(path))
              ..headers.addAll(headers)
              ..body = body == null ? '' : jsonEncode(body),
          )
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw ApiNetworkException();
    } on http.ClientException {
      throw ApiNetworkException();
    }

    final serverTime = int.tryParse(response.headers['x-server-time'] ?? '');
    if (serverTime != null) {
      _clockOffset = DateTime.fromMillisecondsSinceEpoch(
        serverTime,
      ).difference(DateTime.now());
    }

    if (response.statusCode == 401 && authenticate && retryAfterRefresh) {
      try {
        // Parallel reads may all receive 401 for the same expired token.
        // Rotate it once, and let late responses use the replacement.
        await (_refreshing ??= withSessionLock(
          () async {
            final latest = await _tokens.read();
            if (latest == null) throw ApiUnauthorizedException();
            if (headers['Authorization'] == 'Bearer ${latest.accessToken}') {
              await _refresh();
            }
          },
          shared: _tokens.isPersistent,
        ).whenComplete(() => _refreshing = null));
        return await _request(
          method,
          path,
          body: body,
          retryAfterRefresh: false,
        );
      } on ApiUnauthorizedException {
        await _tokens.clear();
        await onUnauthorized?.call();
        throw ApiUnauthorizedException();
      }
    }
    if (response.statusCode == 401) {
      if (authenticate) await onUnauthorized?.call();
      if (!authenticate) {
        throw ApiException(_errorMessage(response), statusCode: 401);
      }
      throw ApiUnauthorizedException();
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _errorMessage(response),
        statusCode: response.statusCode,
      );
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }

  Future<void> _refresh() async {
    final tokens = await _tokens.read();
    if (tokens == null) throw ApiUnauthorizedException();
    dynamic data;
    try {
      data = await _request(
        'POST',
        'api/auth/refresh',
        body: {'refresh_token': tokens.refreshToken},
        authenticate: false,
        retryAfterRefresh: false,
      );
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        // HTTP has no Web Locks. Another tab may have rotated this token while
        // our request was in flight; allow its response to reach shared storage.
        if (_tokens.isPersistent) {
          for (var attempt = 0; attempt < 20; attempt++) {
            final latest = await _tokens.read();
            if (latest == null) break;
            if (latest.refreshToken != tokens.refreshToken) return;
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        throw ApiUnauthorizedException();
      }
      rethrow;
    }
    await _tokens.write(AuthTokens.fromJson(data as Map<String, dynamic>));
  }

  String _errorMessage(http.Response response) {
    try {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final detail = json['detail'];
      if (detail is String) return detail;
      if (detail is List) {
        return detail.map((item) => item['msg'] ?? 'Invalid value').join('\n');
      }
      return 'Request failed (${response.statusCode}).';
    } catch (_) {
      return 'Request failed.';
    }
  }
}
