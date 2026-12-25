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

// Equal timestamps exercise the ID tie-breaker on both sides of local midnight.
List<Map<String, dynamic>> midnightHistory(int newer, int older) {
  final midnight = DateTime(2026, 4, 4);
  return [
    for (var id = newer + older; id > 0; id--)
      historyRow(
        id,
        'Session $id',
        id > older ? midnight : midnight.subtract(const Duration(minutes: 1)),
      ),
  ];
}

Map<String, dynamic> historyPage(List<Map<String, dynamic>> rows, Uri uri) {
  final query = uri.queryParameters;
  final cursor = int.tryParse(query['before_id'] ?? '');
  final limit = int.parse(query['limit']!);
  return {
    'entries': rows
        .where((row) => cursor == null || (row['id'] as int) < cursor)
        .take(limit)
        .toList(),
  };
}
