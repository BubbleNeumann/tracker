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
import 'package:tracker_mobile/main.dart';
import 'package:tracker_mobile/models.dart';
import 'test_support.dart';

void main() {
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
          if (path == '/api/entries') await history.future;
          Object? data;
          switch (path) {
            case '/api/auth/status':
              data = {'required': false};
            case '/api/projects':
              data = request.url.queryParameters['since'] == '1'
                  ? {'unchanged': true}
                  : {
                      'version': 1,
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
              data = completed;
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
      requests.clear();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(requests, ['/api/projects']);
      history.complete();
      await tester.pumpAndSettle();
      expect(find.text('Total time'), findsOneWidget);
      statsCalls = 0;
      await tester.tap(find.text('Timer'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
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
      expect(completed, hasLength(1));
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
        find.widgetWithText(TextField, 'Test project'),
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
