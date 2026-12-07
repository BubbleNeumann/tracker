// Run only against the disposable server described in mobile/README.md.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tracker_mobile/api_client.dart';
import 'package:tracker_mobile/config.dart';
import 'package:tracker_mobile/offline_client.dart';
import 'test_support.dart';

void main() {
  const enabled = bool.fromEnvironment('OFFLINE_TEST_SERVER');
  test(
    'real server round trip, offline restart, conflict choice and deletion',
    () async {
      expect(AppConfig.endpoint('').host, '127.0.0.1');
      final tokens = MemoryTokens(), disk = MemoryStorage();
      var online = true;
      final transport = http.Client();
      final remote = ApiClient(
        tokens,
        client: MockClient((request) async {
          if (!online) throw http.ClientException('Offline test');
          final forwarded = http.Request(request.method, request.url)
            ..headers.addAll(request.headers)
            ..bodyBytes = request.bodyBytes;
          return http.Response.fromStream(await transport.send(forwarded));
        }),
      );
      final login = await remote.login(
        'offline-test-user',
        'offline-test-password',
      );
      await tokens.write(login);
      var device = OfflineClient(tokens, storage: disk, remote: remote);
      await device.load();
      await device.unlock('offline-test-user', true);
      online = false;
      final project = await device.createProject(name: 'Offline integration');
      final entry = await device.createEntry(
        title: 'Created offline',
        projectId: project.id,
        startTime: '2026-12-01T10:00:00Z',
        endTime: '2026-12-01T11:00:00Z',
        tags: ['Book'],
      );
      await device.sync();
      expect(device.unreachable, isTrue);
      // A replacement client loads exactly the disk state, including the queued batch.
      final secondRemote = ApiClient(tokens);
      device.close();
      device = OfflineClient(tokens, storage: disk, remote: secondRemote);
      await device.load();
      expect(
        (await device.entries(projectId: project.id)).single.title,
        'Created offline',
      );
      await device.sync();
      expect(device.syncError, isNull);
      expect(device.dirty, isFalse);
      final permanent = (await device.entries())
          .where((e) => e.title == 'Created offline')
          .single;
      expect(permanent.id, greaterThan(0));
      expect(permanent.tags, ['Book']);
      // An already-open editor can still save using its temporary record ID.
      await device.updateEntry(entry.id, {'title': 'Device version'});
      final web = ApiClient(tokens);
      await web.updateEntry(permanent.id, {'title': 'Server version'});
      await device.sync();
      expect(device.conflicts.length, 1);
      expect(jsonEncode(device.conflicts), contains('Server version'));
      await device.resolve(device.conflicts.single, useLocal: true);
      await device.sync();
      expect(device.dirty, isFalse);
      expect(
        (await web.entries()).where((e) => e.id == permanent.id).single.title,
        'Device version',
      );
      // Deleting a tag offline must preserve an entry newly using it on the web.
      final tag = (await device.tags(permanent.projectId)).single;
      await device.deleteTag(tag.id);
      final added = await web.createEntry(
        title: 'New server entry',
        projectId: permanent.projectId,
        startTime: '2026-12-02T10:00:00Z',
        endTime: '2026-12-02T11:00:00Z',
        tags: ['Book'],
      );
      await device.sync();
      final conflict = device.conflicts.firstWhere((c) => c['table'] == 'tags');
      await device.resolve(conflict, useLocal: true);
      await device.sync();
      expect(device.conflicts, isEmpty);
      expect(device.syncError, isNull);
      expect(
        (await web.entries()).where((e) => e.id == added.id).single.tags,
        isEmpty,
      );
      await device.deleteProject(project.id);
      await device.sync();
      expect(
        (await web.projects()).any((p) => p.name == 'Offline integration'),
        isFalse,
      );
      device.close();
      web.close();
      transport.close();
    },
    skip: !enabled,
  );
}
