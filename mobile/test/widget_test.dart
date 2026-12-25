// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tracker_mobile/api_client.dart';
import 'package:tracker_mobile/app_session.dart';
import 'package:tracker_mobile/editors.dart';
import 'package:tracker_mobile/entry_card.dart';
import 'package:tracker_mobile/main.dart';
import 'package:tracker_mobile/models.dart';
import 'package:tracker_mobile/offline_client.dart';
import 'test_support.dart';

void main() {
  testWidgets('drag projects without switching the active timer', (
    tester,
  ) async {
    final tokens = MemoryTokens();
    final remote = ApiClient(
      tokens,
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'projects': [
              for (var i = 1; i <= 3; i++)
                {'id': i, 'name': 'Project $i', 'color': '#7cff2e'},
            ],
            'entries': [
              {
                ...historyRow(1, 'Active work', DateTime.now()),
                'end_time': null,
                'paused_at': null,
                'tag_ids': [],
              },
            ],
            'tags': [],
          }),
          200,
        ),
      ),
    );
    final offline = OfflineClient(
      tokens,
      storage: MemoryStorage(),
      remote: remote,
    );
    await offline.load();
    await offline.unlock('user', true);
    final session = AppSession(tokens, client: offline);
    await session.restore();
    await tester.pumpWidget(TrackerApp(session));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Project options'));
    await tester.pumpAndSettle();
    final handle = find.byTooltip('Drag to reorder Project 1');
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect((await offline.projects()).map((p) => p.id), [2, 3, 1]);
    expect(
      tester.getCenter(handle).dy,
      greaterThan(
        tester.getCenter(find.byTooltip('Drag to reorder Project 3')).dy,
      ),
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Project 1'), findsOneWidget);
    expect(find.text('Active work'), findsOneWidget);
    await tester.tap(find.byTooltip('Project options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Project 2'));
    await tester.pumpAndSettle();
    expect(find.text('Project 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  for (final width in [320.0, 390.0, 768.0, 1440.0]) {
    testWidgets('timer, pause, stop, stats and project edit at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Map<String, dynamic>? running;
      final completed = <Map<String, dynamic>>[];
      final history = Completer<void>();
      var firstHistory = true;
      var version = 1;
      final since = <String>[];
      var statsCalls = 0;
      final requests = <String>[];
      var projectName = 'Test project';
      final store = MemoryTokens();
      final api = ApiClient(
        store,
        client: MockClient((request) async {
          final path = request.url.path;
          requests.add(path);
          if (path.startsWith('/api/stats')) statsCalls++;

          Object? data;
          switch (path) {
            case '/api/auth/status':
              data = {'required': false};
            case '/api/projects':
              final revision = request.url.queryParameters['since'];
              if (revision != null) since.add(revision);
              data = revision == '$version'
                  ? {'unchanged': true}
                  : {
                      'version': version,
                      'running': [?running],
                      'projects': [
                        {'id': 1, 'name': projectName, 'color': '#7cff2e'},
                      ],
                    };
            case '/api/projects/1':
              projectName = jsonDecode(request.body)['name'] as String;
              data = {'id': 1, 'name': projectName, 'color': '#7cff2e'};
            case '/api/tags':
              data = [
                {'id': 1, 'name': 'Focus', 'color': '#4a9eff'},
              ];
            case '/api/entries':
              if (firstHistory) {
                firstHistory = false;
                await history.future;
                data = {
                  'entries': [
                    historyRow(99, 'Stale session', DateTime(2026, 2, 1)),
                  ],
                };
              } else {
                data = {'entries': completed};
              }
            case '/api/timer/running':
              data = [?running];
            case '/api/timer/start':
              final body = jsonDecode(request.body);
              running = {
                'id': 1,
                'title': body['title'],
                'project_id': 1,
                'tags': body['tags'],
                'start_time': DateTime.now().toUtc().toIso8601String(),
                'end_time': null,
                'paused_at': null,
                'paused_seconds': 0,
              };
              data = running;
            case '/api/timer/pause':
              running!['paused_at'] = DateTime.now().toUtc().toIso8601String();
              data = running;
            case '/api/timer/resume':
              running!['paused_at'] = null;
              data = running;
            case '/api/timer/stop':
              running!['end_time'] = DateTime.now().toUtc().toIso8601String();
              completed.add({...running!});
              data = running;
              running = null;
            case '/api/stats':
              data = {
                'total_seconds': 60,
                'total_hours': 0.02,
                'sessions': completed.length,
                'longest_seconds': 60,
                'longest_label': 'Session',
                'daily': [
                  {'date': '2026-11-24', 'seconds': 60},
                ],
                'by_tag': [],
              };
            case '/api/stats/daily':
              data = [
                {'date': '2026-11-24', 'seconds': 60},
              ];
            case '/api/stats/by-tag':
              data = [];
            default:
              throw StateError('Unexpected $path');
          }
          return http.Response(jsonEncode(data), 200);
        }),
      );
      final session = AppSession(store, client: api);
      await session.restore();
      await tester.pumpWidget(TrackerApp(session));
      await tester.pump();
      expect(find.text('Start'), findsOneWidget);
      expect(statsCalls, 0);
      await tester.tap(find.text('Statistics'));
      await tester.pumpAndSettle();
      expect(find.text('Total time'), findsOneWidget);
      expect(statsCalls, 1);
      statsCalls = 0;
      completed.add(historyRow(42, 'Current session', DateTime(2026, 2, 2)));
      await tester.tap(find.text('Timer'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Current session'), findsOneWidget);
      history.complete();
      await tester.pumpAndSettle();
      expect(find.text('Stale session'), findsNothing);
      expect(find.text('Current session'), findsOneWidget);
      requests.clear();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(requests, ['/api/projects']);
      expect(since, ['1']);
      version = 2;
      projectName = 'Updated remotely';
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Updated remotely'), findsOneWidget);
      expect(statsCalls, 0);
      expect(requests, contains('/api/entries'));
      requests.clear();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(since, ['1', '1', '2']);
      expect(requests, ['/api/projects']);
      await tester.enterText(find.byType(TextField).first, 'My session');
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(find.text('My session'), findsOneWidget);
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      expect(find.text('Paused'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(completed, hasLength(2));
      expect(find.text('My session'), findsOneWidget);
      expect(statsCalls, 0);
      await tester.tap(find.text('Statistics'));
      await tester.pumpAndSettle();
      expect(find.text('Total time'), findsOneWidget);
      expect(find.text('Daily activity · last 30 days'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Project options'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit project'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Updated remotely'),
        'Renamed',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(projectName, 'Renamed');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });
  }
  testWidgets(
    'scroll during an unchanged poll loads the next complete day once',
    (tester) async {
      final rows = midnightHistory(40, 22);
      final poll = Completer<void>();
      final cursors = <String?>[];
      var polling = false;
      final tokens = MemoryTokens();
      final api = ApiClient(
        tokens,
        client: MockClient((request) async {
          final query = request.url.queryParameters;
          switch (request.url.path) {
            case '/api/auth/status':
              return http.Response('{"required":false}', 200);
            case '/api/projects':
              if (query['since'] == '1') {
                polling = true;
                await poll.future;
                return http.Response('{"unchanged":true}', 200);
              }
              return http.Response(
                jsonEncode({
                  'version': 1,
                  'running': [],
                  'projects': [
                    {'id': 1, 'name': 'Work', 'color': '#7cff2e'},
                  ],
                }),
                200,
              );
            case '/api/tags':
              return http.Response('[]', 200);
            case '/api/entries':
              cursors.add(query['before_id']);
              return http.Response(
                jsonEncode(historyPage(rows, request.url)),
                200,
              );
            default:
              throw StateError('Unexpected URL ${request.url}');
          }
        }),
      );
      final session = AppSession(tokens, client: api);
      await session.restore();
      await tester.pumpWidget(TrackerApp(session));
      await tester.pumpAndSettle();
      Iterable<int> ids() => tester
          .widgetList<EntryCard>(find.byType(EntryCard))
          .map((card) => card.entry.id);
      expect(ids(), List.generate(40, (i) => 62 - i));
      expect(find.text('00:40:00'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      expect(polling, isTrue);
      await tester.scrollUntilVisible(
        find.byType(LinearProgressIndicator),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(cursors, [null]);
      poll.complete();
      await tester.pumpAndSettle();
      expect(cursors, [null, '23']);
      expect(ids(), List.generate(62, (i) => 62 - i));
      expect(find.text('00:22:00'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('title-only editing preserves timestamps and tags', (
    tester,
  ) async {
    Map<String, dynamic>? changes;
    final entry = Entry.fromJson({
      'id': 1,
      'title': 'Original',
      'project_id': 1,
      'tags': ['Focus'],
      'start_time': '2026-11-24T10:00:37+03:00',
      'end_time': '2026-11-24T11:00:42+03:00',
      'paused_at': null,
      'paused_seconds': 10,
    });
    final api = ApiClient(
      MemoryTokens(),
      client: MockClient((request) async {
        if (request.method == 'PUT') {
          changes = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 1,
              'title': changes!['title'],
              'project_id': 1,
              'tags': ['Focus'],
              'start_time': entry.startTime,
              'end_time': entry.endTime,
              'paused_at': null,
              'paused_seconds': 10,
            }),
            200,
          );
        }
        return http.Response('[{"id":1,"name":"Focus","color":null}]', 200);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => EntryEditor(
                  api: api,
                  projects: const [
                    Project(id: 1, name: 'Project', color: '#7cff2e'),
                  ],
                  projectId: 1,
                  entry: entry,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Original'),
      'Edited',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(changes, {
      'title': 'Edited',
      'project_id': 1,
      'tags': ['Focus'],
    });
    expect(tester.takeException(), isNull);
    api.close();
  });
}
