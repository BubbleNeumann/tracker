import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'api_client.dart';
import 'config.dart';
import 'models.dart';
import 'offline_data.dart';
import 'offline_storage.dart';
import 'offline_storage_stub.dart'
    if (dart.library.io) 'offline_storage_io.dart';

class OfflineClient extends ApiClient {
  OfflineClient(
    super.tokens, {
    ApiClient? remote,
    OfflineStorage? storage,
    DateTime Function()? clock,
  }) : remote = remote ?? ApiClient(tokens),
       storage =
           storage ?? createOfflineStorage(AppConfig.endpoint('').toString()),
       clock = clock ?? DateTime.now {
    this.remote.onUnauthorized = () async {
      needsLogin = true;
      _notify();
    };
  }
  final ApiClient remote;
  final OfflineStorage storage;
  final DateTime Function() clock;
  final changed = ValueNotifier<int>(0);
  final dataChanged = ValueNotifier<int>(0);
  Json _state = {
    'version': 1,
    'base': emptySnapshot(),
    'local': emptySnapshot(),
    'next_id': -1,
    'ready': false,
    'unlocked': false,
    'auth_required': true,
    'owner': '',
    'conflicts': <dynamic>[],
  };
  Future<void> _queue = Future.value();
  Future<void>? _syncing;
  Timer? _timer;
  DateTime? _lastAttempt;
  bool needsLogin = false, unreachable = false;
  String? syncError;
  bool _closed = false;
  void _notify() {
    if (!_closed) changed.value++;
  }

  Map<int, int> projectRemapping = {};
  Json get data => _state['local'] as Json;
  Json get _base => _state['base'] as Json;
  Json get conflictSnapshot =>
      _state['conflict_snapshot'] as Json? ?? emptySnapshot();
  bool get ready => _state['ready'] == true;
  bool get unlocked => _state['unlocked'] == true;
  String get owner => _state['owner'] as String;
  bool get cachedAuthenticationRequired => _state['auth_required'] as bool;
  bool get dirty => !snapshotsEqual(_base, data);
  bool get syncing => _syncing != null;
  List<Json> get conflicts => (_state['conflicts'] as List).cast<Json>();
  String? get lastSync => _state['last_sync'] as String?;
  String get syncLabel => syncing
      ? 'Syncing…'
      : conflicts.isNotEmpty
      ? 'Not synced · conflict'
      : needsLogin
      ? 'Not synced · sign in'
      : dirty || _state['pending'] != null || unreachable || syncError != null
      ? 'Not synced'
      : 'Synced';

  @override
  DateTime get serverNow => clock().add(
    Duration(milliseconds: (_state['clock_offset'] as num?)?.toInt() ?? 0),
  );

  Future<void> load() async {
    final value = await storage.read();
    if (value != null) {
      final saved = (jsonDecode(value) as Map).cast<String, dynamic>();
      if (saved['version'] != 1) {
        throw StateError('Unsupported offline data version');
      }
      _state = saved;
    }
  }

  // All local edits and acknowledgements are persisted serially and atomically.
  // Network waits stay outside this queue so an offline action never waits on IO.
  Future<T> _edit<T>(T Function() action, {bool changesData = true}) {
    final result = Completer<T>();
    _queue = _queue.then((_) async {
      final before = copyJson(_state);
      try {
        final value = action();
        await storage.write(jsonEncode(_state));
        if (changesData && !_closed) dataChanged.value++;
        _notify();
        result.complete(value);
      } catch (e, s) {
        _state = before;
        result.completeError(e, s);
      }
    });
    return result.future;
  }

  Future<void> unlock(String username, bool authenticationRequired) async {
    if (ready && owner.isNotEmpty && owner != username) {
      if (dirty || _state['pending'] != null) {
        throw ApiException(
          'Sync this device’s changes before switching accounts.',
        );
      }
      await _edit(() {
        _state['ready'] = false;
        _state['base'] = emptySnapshot();
        _state['local'] = emptySnapshot();
        _state['conflicts'] = <dynamic>[];
      });
    }
    if (!ready) {
      final snapshot = await remote.syncSnapshot();
      await _edit(() {
        _state['base'] = copyJson(snapshot);
        _state['local'] = copyJson(snapshot);
        _state['ready'] = true;
        _state['clock_offset'] = remote.serverNow
            .difference(clock())
            .inMilliseconds;
        _state['last_sync'] = clock().toUtc().toIso8601String();
      });
    }
    await _edit(() {
      _state['owner'] = username;
      _state['unlocked'] = true;
      _state['auth_required'] = authenticationRequired;
    });
    needsLogin = false;
  }

  void startSyncing() {
    _timer?.cancel();
    unawaited(sync());
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (unreachable ||
          _lastAttempt == null ||
          clock().difference(_lastAttempt!) >= const Duration(minutes: 5)) {
        unawaited(sync());
      }
    });
  }

  void stopSyncing() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> sync() {
    if (!ready || !unlocked || needsLogin || conflicts.isNotEmpty) {
      return Future.value();
    }
    return _syncing ??= _synchronize().whenComplete(() {
      _syncing = null;
      _notify();
    });
  }

  Future<void> _synchronize() async {
    _lastAttempt = clock();
    syncError = null;
    try {
      final prepared = await _edit(() {
        if (_state['pending'] == null && dirty) {
          final random = Random.secure();
          _state['pending'] = {
            'request_id': base64Url.encode(
              List.generate(24, (_) => random.nextInt(256)),
            ),
            'base': copyJson(_base),
            'local': copyJson(data),
          };
        }
        return {'pending': _state['pending'], 'sent': copyJson(data)};
      }, changesData: false);
      final pending = prepared['pending'] as Json?;
      final result = pending == null
          ? {
              'status': 'synced',
              'snapshot': await remote.syncSnapshot(),
              'id_map': <String, dynamic>{},
            }
          : await remote.syncChanges(pending);
      await _edit(() {
        unreachable = false;
        _state['clock_offset'] = remote.serverNow
            .difference(clock())
            .inMilliseconds;
        if (result['status'] == 'conflict') {
          _state['pending'] = null;
          _state['conflicts'] = result['conflicts'];
          _state['conflict_snapshot'] = result['snapshot'];
          return;
        }
        final ids = (result['id_map'] as Map).cast<String, dynamic>();
        final aliases =
            _state.putIfAbsent('aliases', () => <String, dynamic>{}) as Map;
        for (final table in tables) {
          final mapping =
              aliases.putIfAbsent(table, () => <String, dynamic>{}) as Map;
          mapping.addAll(
            (ids[table] as Map?)?.cast<String, dynamic>() ??
                <String, dynamic>{},
          );
        }
        final sent = remap(
          pending?['local'] as Json? ?? prepared['sent'] as Json,
          ids,
        );
        final current = remap(data, ids);
        final snapshot = result['snapshot'] as Json;
        final acknowledged = acknowledge(sent, current, snapshot);
        _state['local'] = acknowledged.local;
        _state['base'] = acknowledged.base;
        _state['pending'] = null;
        _state['last_sync'] = clock().toUtc().toIso8601String();
        projectRemapping = {
          for (final item in ((ids['projects'] as Map?) ?? {}).entries)
            int.parse(item.key as String): item.value as int,
        };
      });
    } on ApiUnauthorizedException {
      needsLogin = true;
    } on ApiNetworkException {
      unreachable = true;
    } catch (e) {
      syncError = '$e';
    }
  }

  Future<void> resolve(Json conflict, {required bool useLocal}) => _edit(() {
    final table = conflict['table'] as String, id = conflict['id'] as int;
    final remoteData = _state['conflict_snapshot'] as Json;
    if (table == 'project_order') {
      // Acknowledge only ordering. Leave names, colors and deletions for
      // the normal three-way merge, even when choosing the server order.
      final remote = indexedRows(remoteData, 'projects');
      final baseline = indexedRows(_base, 'projects');
      for (final row in baseline.values) {
        row['sort_order'] = remote[row['id']]?['sort_order'];
      }
      if (!useLocal) {
        for (final row in rows(data, 'projects')) {
          row['sort_order'] = remote[row['id']]?['sort_order'];
        }
      }
      for (final key in remote.keys.where((id) => !baseline.containsKey(id))) {
        replaceRecord(_base, 'projects', key, remote[key]);
        replaceRecord(data, 'projects', key, {
          ...remote[key]!,
          if (useLocal) 'sort_order': null,
        });
      }
      (_state['conflicts'] as List).removeWhere((c) => c['table'] == table);
      return;
    }
    final remoteRow = record(remoteData, table, id);
    final localRow = record(data, table, id);
    replaceRecord(_base, table, id, remoteRow);
    if (!useLocal) replaceRecord(data, table, id, remoteRow);
    // Choosing a project version also resolves its deletion/cascade as a unit.
    if (table == 'projects' && (localRow == null || remoteRow == null)) {
      for (final child in ['tags', 'entries']) {
        final ids = {
          ...rows(
            _base,
            child,
          ).where((r) => r['project_id'] == id).map((r) => r['id'] as int),
          ...rows(
            remoteData,
            child,
          ).where((r) => r['project_id'] == id).map((r) => r['id'] as int),
          ...rows(
            data,
            child,
          ).where((r) => r['project_id'] == id).map((r) => r['id'] as int),
        };
        for (final key in ids) {
          final value = record(remoteData, child, key);
          replaceRecord(_base, child, key, value);
          if (!useLocal || localRow == null) {
            replaceRecord(data, child, key, useLocal ? null : value);
          }
          (_state['conflicts'] as List).removeWhere(
            (c) => c['table'] == child && c['id'] == key,
          );
        }
      }
    }
    final chosen = record(data, table, id);
    if (chosen != null && table != 'projects') {
      final pid = chosen['project_id'] as int;
      if (record(data, 'projects', pid) == null) {
        final parent =
            record(remoteData, 'projects', pid) ??
            record(_base, 'projects', pid);
        replaceRecord(data, 'projects', pid, parent);
      }
      if (table == 'entries') {
        for (final tid in chosen['tag_ids'] as List) {
          if (record(data, 'tags', tid as int) == null) {
            replaceRecord(
              data,
              'tags',
              tid,
              record(remoteData, 'tags', tid) ?? record(_base, 'tags', tid),
            );
          }
        }
      }
    }
    if (table == 'tags' && (localRow == null || remoteRow == null)) {
      final ids = {
        for (final snapshot in [_base, data, remoteData])
          for (final row in rows(snapshot, 'entries'))
            if ((row['tag_ids'] as List).contains(id)) row['id'] as int,
      };
      for (final key in ids) {
        final serverEntry = record(remoteData, 'entries', key);
        var before = record(_base, 'entries', key);
        var localEntry = record(data, 'entries', key);
        if (before == null && serverEntry != null) {
          replaceRecord(_base, 'entries', key, serverEntry);
          before = record(_base, 'entries', key);
          if (localEntry == null) {
            replaceRecord(data, 'entries', key, serverEntry);
            localEntry = record(data, 'entries', key);
          }
        }
        // A tag choice acknowledges only membership, not concurrent entry edits.
        final serverHasTag =
            (serverEntry?['tag_ids'] as List?)?.contains(id) ?? false;
        if (before != null) {
          (before['tag_ids'] as List).remove(id);
          if (serverHasTag) (before['tag_ids'] as List).add(id);
          (before['tag_ids'] as List).sort();
        }
        if (localEntry != null) {
          if (chosen == null) {
            (localEntry['tag_ids'] as List).remove(id);
          } else if (!useLocal &&
              serverHasTag &&
              !(localEntry['tag_ids'] as List).contains(id)) {
            (localEntry['tag_ids'] as List).add(id);
            (localEntry['tag_ids'] as List).sort();
          }
        }
      }
    }
    (_state['conflicts'] as List).removeWhere(
      (c) => c['table'] == table && c['id'] == id,
    );
  });

  int _id() {
    final id = _state['next_id'] as int;
    _state['next_id'] = id - 1;
    return id;
  }

  int _canonical(String table, int id) =>
      ((_state['aliases'] as Map?)?[table] as Map?)?['$id'] as int? ?? id;

  Json _required(String table, int id) =>
      record(data, table, _canonical(table, id)) ??
      (throw ApiException('Record no longer exists.'));
  void _name(String table, String name, int? projectId, {int? except}) {
    if (except != null) except = _canonical(table, except);
    if (name.isEmpty) throw ApiException('Name required');
    if (rows(data, table).any(
      (r) =>
          r['name'] == name &&
          r['id'] != except &&
          (table == 'projects' || r['project_id'] == projectId),
    )) {
      throw ApiException('That name is already in use.');
    }
  }

  List<int> _tags(int project, List<String> names) {
    project = _canonical('projects', project);
    final ids = <int>[];
    for (final name
        in names.map((n) => n.trim()).where((n) => n.isNotEmpty).toSet()) {
      var tag = rows(data, 'tags')
          .where((r) => r['project_id'] == project && r['name'] == name)
          .firstOrNull;
      if (tag == null) {
        tag = {'id': _id(), 'project_id': project, 'name': name, 'color': null};
        (data['tags'] as List).add(tag);
      }
      ids.add(tag['id'] as int);
    }
    return ids..sort();
  }

  @override
  Future<List<Project>> projects() async =>
      orderedProjects(data).map(Project.fromJson).toList();

  @override
  Future<void> reorderProjects(List<int> previous, List<int> ordered) => _edit(
    () {
      int canonical(int id) => _canonical('projects', id);
      final current = orderedProjects(data).map((row) => row['id']).toList();
      final ids = ordered.map(canonical).toList();
      if (!listEquals(current, previous.map(canonical).toList()) ||
          ids.length != current.length ||
          !ids.toSet().containsAll(current)) {
        throw ApiException('Projects changed. Reopen the menu and try again.');
      }
      final projects = indexedRows(data, 'projects');
      for (final (rank, id) in ids.indexed) {
        projects[id]!['sort_order'] = rank;
      }
    },
  );

  @override
  Future<Project> createProject({
    required String name,
    String color = '#7cff2e',
  }) => _edit(() {
    name = name.trim();
    _name('projects', name, null);
    final row = {'id': _id(), 'name': name, 'color': color};
    (data['projects'] as List).add(row);
    return Project.fromJson(row);
  });
  @override
  Future<Project> updateProject(int id, {String? name, String? color}) =>
      _edit(() {
        final row = _required('projects', id);
        final value = name?.trim() ?? row['name'] as String;
        _name('projects', value, null, except: id);
        row['name'] = value;
        if (color != null) row['color'] = color;
        return Project.fromJson(row);
      });
  @override
  Future<void> deleteProject(int id) => _edit(() {
    id = _canonical('projects', id);
    for (final table in tables) {
      (data[table] as List).removeWhere(
        (r) => table == 'projects' ? r['id'] == id : r['project_id'] == id,
      );
    }
  });
  @override
  Future<List<Tag>> tags(int projectId) async =>
      rows(data, 'tags')
          .where((r) => r['project_id'] == _canonical('projects', projectId))
          .map(Tag.fromJson)
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));
  @override
  Future<Tag> createTag({required int projectId, required String name}) =>
      _edit(() {
        _required('projects', projectId);
        if (name.trim().isEmpty) throw ApiException('Tag name required');
        return Tag.fromJson(_required('tags', _tags(projectId, [name]).single));
      });
  @override
  Future<Tag> updateTag(int id, {String? name, String? color}) => _edit(() {
    final row = _required('tags', id);
    final value = name?.trim() ?? row['name'] as String;
    _name('tags', value, row['project_id'] as int, except: id);
    row['name'] = value;
    if (color != null) row['color'] = color.isEmpty ? null : color;
    return Tag.fromJson(row);
  });
  @override
  Future<void> deleteTag(int id) => _edit(() {
    id = _canonical('tags', id);
    replaceRecord(data, 'tags', id, null);
    for (final row in rows(data, 'entries')) {
      (row['tag_ids'] as List).remove(id);
    }
  });
  @override
  Future<Overview> overview({int? since}) async => (
    projects: await projects(),
    running: await runningTimers(),
    version: null,
  );

  @override
  Future<({List<Entry> rows, bool more})> history({
    int? projectId,
    Entry? before,
    int minimum = 1,
  }) async => (rows: await entries(projectId: projectId), more: false);

  @override
  Future<List<Entry>> entries({int? projectId}) async {
    final id = projectId == null ? null : _canonical('projects', projectId);
    final sorted = [
      for (final row in rows(data, 'entries'))
        if (row['end_time'] != null && (id == null || row['project_id'] == id))
          (row: row, time: DateTime.parse(row['start_time'] as String)),
    ]..sort((a, b) => b.time.compareTo(a.time));
    return [for (final item in sorted) entryModel(data, item.row)];
  }

  @override
  Future<List<Entry>> runningTimers() async => rows(data, 'entries')
      .where((r) => r['end_time'] == null)
      .map((r) => entryModel(data, r))
      .toList();
  @override
  Future<Entry?> currentTimer(int projectId) async => (await runningTimers())
      .where((e) => e.projectId == _canonical('projects', projectId))
      .firstOrNull;
  Json _running(int projectId) =>
      rows(data, 'entries')
          .where(
            (r) =>
                r['project_id'] == _canonical('projects', projectId) &&
                r['end_time'] == null,
          )
          .firstOrNull ??
      (throw ApiException('No timer is running for this project'));
  Json _entry(
    String title,
    int project,
    String start,
    String? end,
    List<String> tags,
  ) {
    project = _canonical('projects', project);
    _required('projects', project);
    final row = {
      'id': _id(),
      'project_id': project,
      'title': title.trim().isEmpty ? 'Untitled' : title.trim(),
      'start_time': start,
      'end_time': end,
      'paused_at': null,
      'paused_seconds': 0.0,
      'tag_ids': _tags(project, tags),
    };
    (data['entries'] as List).add(row);
    return row;
  }

  void _validate(String start, String end, double paused) {
    final seconds =
        DateTime.parse(end).difference(DateTime.parse(start)).inMilliseconds /
        1000;
    if (seconds <= paused) {
      throw ApiException('End must be after start and allow for paused time.');
    }
  }

  @override
  Future<Entry> createEntry({
    required String title,
    required int projectId,
    required String startTime,
    required String endTime,
    List<String> tags = const [],
  }) => _edit(() {
    _validate(startTime, endTime, 0);
    return entryModel(data, _entry(title, projectId, startTime, endTime, tags));
  });
  @override
  Future<Entry> updateEntry(int id, Map<String, dynamic> changes) => _edit(() {
    final row = _required('entries', id);
    final old = entryModel(data, row);
    for (final key in ['title', 'project_id', 'start_time', 'end_time']) {
      if (changes[key] != null) row[key] = changes[key];
    }
    row['project_id'] = _canonical('projects', row['project_id'] as int);
    _required('projects', row['project_id'] as int);
    if (row['end_time'] != null) {
      _validate(
        row['start_time'] as String,
        row['end_time'] as String,
        (row['paused_seconds'] as num).toDouble(),
      );
    }
    if (changes['tags'] != null || old.projectId != row['project_id']) {
      row['tag_ids'] = _tags(
        row['project_id'] as int,
        (changes['tags'] as List?)?.cast<String>() ?? old.tags,
      );
    }
    return entryModel(data, row);
  });
  @override
  Future<void> deleteEntry(int id) => _edit(
    () => replaceRecord(data, 'entries', _canonical('entries', id), null),
  );
  @override
  Future<Entry> startTimer({
    required String title,
    required int projectId,
    List<String> tags = const [],
  }) => _edit(() {
    projectId = _canonical('projects', projectId);
    if (rows(
      data,
      'entries',
    ).any((r) => r['project_id'] == projectId && r['end_time'] == null)) {
      throw ApiException('A timer is already running for this project');
    }
    return entryModel(
      data,
      _entry(title, projectId, serverNow.toUtc().toIso8601String(), null, tags),
    );
  });
  @override
  Future<Entry> pauseTimer(int projectId) => _edit(() {
    final row = _running(projectId);
    if (row['paused_at'] != null) throw ApiException('Timer is already paused');
    row['paused_at'] = serverNow.toUtc().toIso8601String();
    return entryModel(data, row);
  });
  @override
  Future<Entry> resumeTimer(int projectId) => _edit(() {
    final row = _running(projectId);
    if (row['paused_at'] == null) throw ApiException('Timer is not paused');
    row['paused_seconds'] =
        (row['paused_seconds'] as num) +
        max(
          0,
          serverNow
                  .difference(DateTime.parse(row['paused_at'] as String))
                  .inMilliseconds /
              1000,
        );
    row['paused_at'] = null;
    return entryModel(data, row);
  });
  @override
  Future<Entry> stopTimer(int projectId) => _edit(() {
    final row = _running(projectId);
    row['end_time'] = row['paused_at'] ?? serverNow.toUtc().toIso8601String();
    row['paused_at'] = null;
    return entryModel(data, row);
  });
  LocalStatistics _statistics(int? id) => LocalStatistics(
    data,
    id == null ? null : _canonical('projects', id),
    serverNow,
  );
  @override
  Future<Statistics> statistics({int? projectId}) async {
    final stats = _statistics(projectId);
    return (
      summary: stats.summary(),
      daily: stats.daily(),
      byTag: stats.byTag(),
    );
  }

  @override
  Future<StatsSummary> stats({int? projectId}) async =>
      _statistics(projectId).summary();
  @override
  Future<List<DailyStat>> dailyStats({int? projectId}) async =>
      _statistics(projectId).daily();
  @override
  Future<List<TagStat>> tagStats({int? projectId}) async =>
      _statistics(projectId).byTag();
  @override
  Future<bool> authenticationRequired() => remote.authenticationRequired();
  @override
  Future<AuthTokens> login(String username, String password) =>
      remote.login(username, password);
  @override
  Future<void> logout() async {
    if (dirty || _state['pending'] != null) {
      throw ApiException(
        'Sync your changes before logging out. Your offline data is safe on this device.',
      );
    }
    await remote.logout();
    await _edit(() {
      _state['unlocked'] = false;
    });
    stopSyncing();
  }

  @override
  void close() {
    _closed = true;
    stopSyncing();
    remote.close();
    super.close();
    dataChanged.dispose();
    changed.dispose();
  }
}
