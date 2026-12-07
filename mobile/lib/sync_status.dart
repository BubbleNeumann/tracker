// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'app_session.dart';
import 'offline_client.dart';
import 'offline_data.dart';
import 'widgets.dart';

class SyncStatus extends StatelessWidget {
  const SyncStatus({required this.client, required this.session, super.key});
  final OfflineClient client;
  final AppSession session;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: client.changed,
    builder: (_, _, _) => TextButton.icon(
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => _SyncDialog(client: client, session: session),
      ),
      icon: Icon(
        client.syncing
            ? Icons.sync
            : client.syncLabel == 'Synced'
            ? Icons.cloud_done_outlined
            : Icons.cloud_upload_outlined,
        size: 16,
      ),
      label: Text(client.syncLabel, style: const TextStyle(fontSize: 12)),
      style: TextButton.styleFrom(
        foregroundColor: client.syncLabel == 'Synced'
            ? green
            : const Color(0xffffb74d),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
    ),
  );
}

class _SyncDialog extends StatefulWidget {
  const _SyncDialog({required this.client, required this.session});
  final OfflineClient client;
  final AppSession session;
  @override
  State<_SyncDialog> createState() => _SyncDialogState();
}

class _SyncDialogState extends State<_SyncDialog> {
  late final username = TextEditingController(text: widget.client.owner);
  final password = TextEditingController();
  String? error;
  bool busy = false;
  @override
  void dispose() {
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String describe(Json? row, String table, {bool server = false}) {
    if (row == null) return 'Deleted / not present';
    if (table != 'entries') {
      return '${row['name']}\nColor: ${row['color'] ?? 'Default'}';
    }
    final snapshot = server
        ? widget.client.conflictSnapshot
        : widget.client.data;
    final project = record(snapshot, 'projects', row['project_id'] as int);
    final tags = (row['tag_ids'] as List)
        .map(
          (id) => record(snapshot, 'tags', id as int)?['name'] ?? 'Deleted tag',
        )
        .join(', ');
    return '${row['title']}\nProject: ${project?['name'] ?? 'Deleted project'}\nStart: ${row['start_time']}\nEnd: ${row['end_time'] ?? 'Running'}\nPaused: ${row['paused_at'] ?? 'No'}\nPaused seconds: ${row['paused_seconds']}\nTags: ${tags.isEmpty ? 'None' : tags}';
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: widget.client.changed,
    builder: (_, _, _) {
      final client = widget.client;
      return AlertDialog(
        title: Text(client.syncLabel),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Changes are saved on this device immediately. Sync runs every 5 minutes while the app is open. If offline, it retries every 30 seconds.',
                ),
                if (client.lastSync != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'Last synced: ${DateTime.parse(client.lastSync!).toLocal()}',
                    ),
                  ),
                if (client.syncError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      client.syncError!,
                      style: const TextStyle(color: red),
                    ),
                  ),
                if (client.needsLogin) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Sign in again to sync. Your offline changes are kept.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: username,
                    decoration: const InputDecoration(hintText: 'Username'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: password,
                    obscureText: true,
                    decoration: const InputDecoration(hintText: 'Password'),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            final message = await widget.session.signIn(
                              username.text,
                              password.text,
                            );
                            if (message != null) throw Exception(message);
                            password.clear();
                            await client.sync();
                          }),
                    child: const Text('Sign in and sync'),
                  ),
                ],
                if (client.conflicts.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Text(
                      'Both versions are retained until you choose. Project deletion choices also apply to its entries and tags.',
                    ),
                  ),
                for (final conflict in client.conflicts) ...[
                  const Divider(height: 24),
                  Text(conflict['reason'] as String),
                  const SizedBox(height: 12),
                  const Text('On this device', style: TextStyle(color: green)),
                  SelectableText(
                    describe(
                      record(
                        client.data,
                        conflict['table'] as String,
                        conflict['id'] as int,
                      ),
                      conflict['table'] as String,
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => run(
                            () => client.resolve(conflict, useLocal: true),
                          ),
                    child: const Text('Use device version'),
                  ),
                  const Text('On server', style: TextStyle(color: green)),
                  SelectableText(
                    describe(
                      conflict['server'] as Json?,
                      conflict['table'] as String,
                      server: true,
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => run(
                            () => client.resolve(conflict, useLocal: false),
                          ),
                    child: const Text('Use server version'),
                  ),
                ],
                if (error != null)
                  Text(error!, style: const TextStyle(color: red)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed:
                busy ||
                    client.syncing ||
                    client.needsLogin ||
                    client.conflicts.isNotEmpty
                ? null
                : () => run(client.sync),
            child: const Text('Sync now'),
          ),
        ],
      );
    },
  );
}
