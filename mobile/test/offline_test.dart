import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tracker_mobile/api_client.dart';
import 'package:tracker_mobile/app_session.dart';
import 'package:tracker_mobile/offline_client.dart';
import 'package:tracker_mobile/offline_data.dart';
import 'test_support.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:tracker_mobile/main.dart';

Json initial() => {
  'projects': <Json>[
    {'id': 1, 'name': 'Test', 'color': '#7cff2e'},
  ],
  'tags': <dynamic>[],
  'entries': <dynamic>[],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a drag during sync preserves all positions and their original baseline',
    () {
      Json ranked(String order) => {
        ...emptySnapshot(),
        'projects': <Json>[
          for (final name in 'ABCD'.split(''))
            {
              'id': name.codeUnitAt(0),
              'name': name,
              'sort_order': order.indexOf(name),
            },
        ],
      };
      final sent = ranked('ABCD');
      final device = ranked('BACD');
      final server = ranked('DABC');
      rows(server, 'projects').last['name'] = 'Renamed';
      final merged = acknowledge(sent, device, server);
      expect(orderedProjects(merged.local).map((p) => p['sort_order']), [
        0,
        1,
        2,
        3,
      ]);
      expect(orderedProjects(merged.local).map((p) => p['name']), [
        'B',
        'A',
        'C',
        'Renamed',
      ]);
      expect(orderedProjects(merged.base).map((p) => p['name']), [
        'A',
        'B',
        'C',
        'Renamed',
      ]);
      for (final row in rows(server, 'projects')) {
        row['sort_order'] = (row['sort_order'] as int) + 1;
      }
      rows(server, 'projects').add({'id': 99, 'name': 'New', 'sort_order': 0});
      final withNew = acknowledge(sent, device, server);
      expect(orderedProjects(withNew.local).last['name'], 'New');
      expect(record(withNew.local, 'projects', 99)!['sort_order'], isNull);
      expect(record(withNew.base, 'projects', 99)!['sort_order'], isNull);
    },
  );
  test(
    'concurrent pull keeps the original edit baseline and missing parents',
    () {
      final before = initial();
      final edited = copyJson(before);
      rows(edited, 'projects').single['name'] = 'Device';
      final remote = initial();
      rows(remote, 'projects').single['name'] = 'Server';
      final result = acknowledge(before, edited, remote);
      expect(rows(result.base, 'projects').single['name'], 'Test');
      expect(rows(result.local, 'projects').single['name'], 'Device');
      final current = copyJson(before);
      rows(current, 'entries').add({
        'id': -1,
        'project_id': 1,
        'title': 'New',
        'start_time': '2026-12-01T10:00:00Z',
        'end_time': null,
        'paused_at': null,
        'paused_seconds': 0.0,
        'tag_ids': <int>[],
      });
      final deleted = emptySnapshot();
      final kept = acknowledge(before, current, deleted);
      expect(rows(kept.local, 'projects').single['id'], 1);
      expect(rows(kept.base, 'projects').single['id'], 1);
      expect(rows(kept.local, 'entries').single['title'], 'New');
    },
  );

  testWidgets(
    'Android offline status fits a narrow screen and sync schedule stops when hidden',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var now = DateTime.utc(2026, 12, 1), reads = 0;
      final tokens = MemoryTokens(), disk = MemoryStorage();
      final remote = ApiClient(
        tokens,
        client: MockClient((_) async {
          reads++;
          return http.Response(jsonEncode(initial()), 200);
        }),
      );
      final offline = OfflineClient(
        tokens,
        storage: disk,
        remote: remote,
        clock: () => now,
      );
      await offline.load();
      await offline.unlock('user', true);
      final session = AppSession(tokens, client: offline);
      await session.restore();
      await tester.pumpWidget(TrackerApp(session));
      await tester.pumpAndSettle();
      expect(offline.syncError, isNull);
      expect(offline.syncLabel, 'Synced');
      expect(find.text('Synced'), findsOneWidget);
      final initialReads = reads;
      now = now.add(const Duration(minutes: 4));
      await tester.pump(const Duration(minutes: 4));
      await tester.pumpAndSettle();
      expect(reads, initialReads);
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(reads, initialReads + 1);
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.paused);
      now = now.add(const Duration(minutes: 10));
      await tester.pump(const Duration(minutes: 10));
      await tester.pumpAndSettle();
      expect(reads, initialReads + 1);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(reads, initialReads + 2);
      now = now.add(const Duration(minutes: 5));
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(reads, initialReads + 3);

      // Change the client directly, without a UI action triggering reload().
      await offline.startTimer(title: 'Offline', projectId: 1);
      await tester.pumpAndSettle();
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('Pause'), findsOneWidget);
      now = now.add(const Duration(minutes: 2));
      await offline.pauseTimer(1);
      await tester.pumpAndSettle();
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('00:02:00'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Not synced'), findsOneWidget);
      await tester.tap(find.text('Not synced'));
      await tester.pumpAndSettle();
      expect(find.text('Sync now'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );
  test(
    'offline timer, pause, restart, edits and statistics persist without network',
    () async {
      var now = DateTime.utc(2026, 12, 1, 10);
      var online = true;
      final disk = MemoryStorage(), tokens = MemoryTokens();
      ApiClient remote() => ApiClient(
        tokens,
        client: MockClient((_) async {
          if (!online) throw http.ClientException('Offline');
          return http.Response(jsonEncode(initial()), 200);
        }),
      );
      final first = OfflineClient(
        tokens,
        storage: disk,
        remote: remote(),
        clock: () => now,
      );
      await first.load();
      await first.unlock('user', true);
      online = false;
      await first.startTimer(title: 'Read', projectId: 1, tags: ['Book']);
      now = now.add(const Duration(minutes: 10));
      await first.pauseTimer(1);
      first.close();
      final second = OfflineClient(
        tokens,
        storage: disk,
        remote: remote(),
        clock: () => now,
      );
      await second.load();
      expect(second.unlocked, isTrue);
      expect((await second.currentTimer(1))!.pausedAt, isNotNull);
      now = now.add(const Duration(minutes: 5));
      await second.resumeTimer(1);
      now = now.add(const Duration(minutes: 10));
      final ended = await second.stopTimer(1);
      expect(ended.durationSeconds(now), 1200);
      final stats = await second.statistics(projectId: 1);
      expect(stats.summary.totalSeconds, 1200);
      expect(stats.summary.sessions, 1);
      expect(stats.daily.single.seconds, 1200);
      expect(stats.byTag.single.tag, 'Book');
      expect(stats.byTag.single.seconds, 1200);
      await second.updateTag((await second.tags(1)).single.id, name: 'Reading');
      expect((await second.entries()).single.tags, ['Reading']);
      await second.updateEntry(ended.id, {'title': 'Edited offline'});
      await second.sync();
      expect(second.unreachable, isTrue);
      expect(second.dirty, isTrue);
      expect((await second.entries()).single.title, 'Edited offline');
      await expectLater(second.logout(), throwsA(isA<ApiException>()));
      disk.fail = true;
      await expectLater(second.deleteEntry(ended.id), throwsException);
      expect((await second.entries()).length, 1);
      disk.fail = false;
      await second.deleteEntry(ended.id);
      expect(await second.entries(), isEmpty);
      second.close();
    },
  );

  test(
    'lost response retries the same batch after restart; edits in flight survive',
    () async {
      final disk = MemoryStorage(), tokens = MemoryTokens();
      Json? receipt, firstRequest;
      var drop = true;
      final responseReady = Completer<void>(), release = Completer<void>();
      ApiClient remote() => ApiClient(
        tokens,
        client: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(jsonEncode(initial()), 200);
          }
          final body = jsonDecode(request.body) as Json;
          if (firstRequest == null) {
            firstRequest = body;
            final local = body['local'] as Json;
            final id = (local['entries'] as List).single['id'] as int;
            final ids = {
              'projects': <String, dynamic>{},
              'tags': <String, dynamic>{},
              'entries': {'$id': 8},
            };
            receipt = {
              'status': 'synced',
              'snapshot': remap(local, ids),
              'id_map': ids,
            };
          } else {
            expect(body, firstRequest);
          }
          if (drop) {
            drop = false;
            throw http.ClientException('Response lost');
          }
          responseReady.complete();
          await release.future;
          return http.Response(jsonEncode(receipt), 200);
        }),
      );
      final one = OfflineClient(tokens, storage: disk, remote: remote());
      await one.load();
      await one.unlock('user', true);
      final entry = await one.startTimer(title: 'Before', projectId: 1);
      await one.sync();
      one.close();
      final two = OfflineClient(tokens, storage: disk, remote: remote());
      await two.load();
      final sync = two.sync();
      await responseReady.future;
      await two.updateEntry(entry.id, {'title': 'Edited during upload'});
      release.complete();
      await sync;
      expect((await two.runningTimers()).single.id, 8);
      expect((await two.runningTimers()).single.title, 'Edited during upload');
      expect(two.dirty, isTrue);
      two.close();
    },
  );

  test(
    'cached session opens offline and conflict choices persist until resolved',
    () async {
      final disk = MemoryStorage(), tokens = MemoryTokens();
      var online = true;
      final remote = ApiClient(
        tokens,
        client: MockClient((request) async {
          if (!online) throw http.ClientException('Offline');
          if (request.method == 'GET') {
            return http.Response(jsonEncode(initial()), 200);
          }
          final server = initial();
          (server['projects'] as List).single['name'] = 'Server';
          return http.Response(
            jsonEncode({
              'status': 'conflict',
              'snapshot': server,
              'conflicts': [
                {
                  'table': 'projects',
                  'id': 1,
                  'reason': 'Changed on both devices',
                  'local': {'id': 1, 'name': 'Device', 'color': '#7cff2e'},
                  'server': (server['projects'] as List).single,
                },
              ],
            }),
            200,
          );
        }),
      );
      final offline = OfflineClient(tokens, storage: disk, remote: remote);
      await offline.load();
      await offline.unlock('user', true);
      await offline.updateProject(1, name: 'Device');
      await offline.sync();
      expect(offline.conflicts.length, 1);
      online = false;
      final session = AppSession(tokens, client: offline);
      await session.restore();
      expect(session.signedIn, isTrue);
      expect(session.error, isNull);
      await offline.resolve(offline.conflicts.single, useLocal: false);
      expect((await offline.projects()).single.name, 'Server');
      expect(offline.dirty, isFalse);
      session.dispose();
    },
  );
}
