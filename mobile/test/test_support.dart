import 'package:tracker_mobile/models.dart';
import 'package:tracker_mobile/token_store.dart';
import 'package:tracker_mobile/offline_storage.dart';

class MemoryStorage implements OfflineStorage {
  String? value;
  bool fail = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async {
    if (fail) throw Exception('Disk full');
    this.value = value;
  }
}

class MemoryTokens extends TokenStore {
  AuthTokens? value;
  @override
  Future<AuthTokens?> read() async => value;
  @override
  Future<void> write(AuthTokens tokens) async {
    value = tokens;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

Map<String, dynamic> historyRow(int id, String title, DateTime start) => {
  'id': id,
  'title': title,
  'project_id': 1,
  'tags': <String>[],
  'start_time': start.toUtc().toIso8601String(),
  'end_time': start.add(const Duration(minutes: 1)).toUtc().toIso8601String(),
  'paused_seconds': 0,
};
