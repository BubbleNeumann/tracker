import 'dart:convert';
import 'models.dart';

const tables = ['projects', 'tags', 'entries'];
typedef Json = Map<String, dynamic>;

Json copyJson(Json value) =>
    (jsonDecode(jsonEncode(value)) as Map).cast<String, dynamic>();
Json emptySnapshot() => {for (final table in tables) table: <dynamic>[]};
List<Json> rows(Json data, String table) => (data[table] as List).cast<Json>();
Map<int, Json> indexedRows(Json data, String table) => {
  for (final row in rows(data, table)) row['id'] as int: row,
};
Json? record(Json data, String table, int id) =>
    rows(data, table).where((r) => r['id'] == id).firstOrNull;
void replaceRecord(Json data, String table, int id, Json? value) {
  (data[table] as List).removeWhere((r) => r['id'] == id);
  if (value != null) (data[table] as List).add(copyJson(value));
}

bool same(dynamic a, dynamic b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && same(a[k], b[k]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        List.generate(a.length, (i) => i).every((i) => same(a[i], b[i]));
  }
  return a == b;
}

bool snapshotsEqual(Json a, Json b) => tables.every((table) {
  final right = indexedRows(b, table);
  return rows(a, table).length == right.length &&
      rows(a, table).every((r) => same(r, right[r['id']]));
});

Json remap(Json source, Json ids) {
  final result = copyJson(source);
  int id(String table, int value) =>
      (ids[table] as Map?)?['$value'] as int? ?? value;
  for (final table in tables) {
    for (final row in rows(result, table)) {
      row['id'] = id(table, row['id'] as int);
      if (table != 'projects') {
        row['project_id'] = id('projects', row['project_id'] as int);
      }
      if (table == 'entries') {
        row['tag_ids'] =
            (row['tag_ids'] as List).map((v) => id('tags', v as int)).toList()
              ..sort();
      }
    }
  }
  return result;
}

// Reapply edits made while an upload was in flight onto its acknowledged result.
Json rebase(Json sent, Json current, Json acknowledged) {
  final result = copyJson(acknowledged);
  for (final table in tables) {
    final beforeRows = indexedRows(sent, table),
        afterRows = indexedRows(current, table),
        merged = indexedRows(result, table);
    final ids = {...beforeRows.keys, ...afterRows.keys};
    for (final id in ids) {
      final before = beforeRows[id], after = afterRows[id];
      if (!same(before, after)) {
        if (after == null) {
          merged.remove(id);
        } else {
          merged[id] = copyJson(after);
        }
      }
    }
    result[table] = merged.values.toList();
  }
  return result;
}

({Json base, Json local}) acknowledge(Json sent, Json current, Json remote) {
  final base = copyJson(remote);
  final local = rebase(sent, current, remote);
  for (final table in tables) {
    final beforeRows = indexedRows(sent, table),
        afterRows = indexedRows(current, table),
        baseline = indexedRows(base, table);
    final ids = {...beforeRows.keys, ...afterRows.keys};
    for (final id in ids) {
      if (!same(beforeRows[id], afterRows[id])) {
        // An edit during an upload/download was made against the sent version,
        // not against unseen server changes. Keep that baseline for conflict detection.
        final before = beforeRows[id];
        if (before == null) {
          baseline.remove(id);
        } else {
          baseline[id] = copyJson(before);
        }
      }
    }
    base[table] = baseline.values.toList();
  }
  void retainParent(String table, int id) {
    if (record(local, table, id) == null &&
        record(current, table, id) != null) {
      replaceRecord(local, table, id, record(current, table, id));
      replaceRecord(base, table, id, record(sent, table, id));
    }
  }

  for (final entry in rows(local, 'entries')) {
    for (final id in entry['tag_ids'] as List) {
      retainParent('tags', id as int);
    }
  }
  for (final table in ['tags', 'entries']) {
    for (final row in rows(local, table)) {
      retainParent('projects', row['project_id'] as int);
    }
  }
  // Ordering is one change across all projects. The per-row merge above
  // would otherwise mix unchanged positions with a concurrent remote drag.
  final before = indexedRows(sent, 'projects');
  final after = indexedRows(current, 'projects');
  final moved = after.entries.any(
    (item) => item.value['sort_order'] != before[item.key]?['sort_order'],
  );
  final server = indexedRows(remote, 'projects');
  void restoreRanks(Json target, Map<int, Json> source) {
    for (final row in rows(target, 'projects')) {
      final original = source[row['id']];
      if (original == null) {
        // Server-only projects were absent when the device chose its order.
        if (moved) row['sort_order'] = null;
        continue;
      }
      if (original.containsKey('sort_order')) {
        row['sort_order'] = original['sort_order'];
      } else {
        row.remove('sort_order');
      }
    }
  }

  restoreRanks(local, moved ? after : server);
  restoreRanks(base, moved ? before : server);
  return (base: base, local: local);
}

Entry entryModel(Json snapshot, Json row) => Entry.fromJson({
  ...row,
  'tags': [
    for (final id in row['tag_ids'] as List)
      if (record(snapshot, 'tags', id as int) case final tag?) tag['name'],
  ]..sort(),
});

class LocalStatistics {
  LocalStatistics(this.data, this.projectId, this.now);
  final Json data;
  final int? projectId;
  final DateTime now;
  late final List<Entry> entries = rows(data, 'entries')
      .where(
        (r) =>
            r['end_time'] != null &&
            (projectId == null || r['project_id'] == projectId),
      )
      .map((r) => entryModel(data, r))
      .toList();
  StatsSummary summary() {
    double total = 0, longest = 0;
    String? label;
    final list = entries..sort((a, b) => a.id.compareTo(b.id));
    for (final entry in list) {
      final seconds = entry.durationSeconds(now);
      total += seconds;
      if (seconds > longest) {
        longest = seconds;
        label = entry.tags.firstOrNull ?? entry.title;
      }
    }
    return StatsSummary(
      totalSeconds: total,
      sessions: list.length,
      longestSeconds: longest,
      longestLabel: label,
    );
  }

  List<DailyStat> daily() {
    final totals = <String, double>{};
    for (final entry in entries) {
      final date = entry.startTime.substring(0, 10);
      totals[date] = (totals[date] ?? 0) + entry.durationSeconds(now);
    }
    return [
      for (final key in totals.keys.toList()..sort())
        DailyStat(date: key, seconds: totals[key]!),
    ];
  }

  List<TagStat> byTag() {
    final totals = <String, TagStat>{};
    for (final entry in entries) {
      final project = record(data, 'projects', entry.projectId);
      if (project == null) continue;
      for (final tag in entry.tags) {
        final key = '${entry.projectId}:$tag';
        totals[key] = TagStat(
          tag: tag,
          projectId: entry.projectId,
          projectName: project['name'] as String,
          projectColor: project['color'] as String,
          seconds: (totals[key]?.seconds ?? 0) + entry.durationSeconds(now),
        );
      }
    }
    return totals.values.toList()
      ..sort((a, b) => b.seconds.compareTo(a.seconds));
  }
}

List<Json> orderedProjects(Json data) =>
    rows(data, 'projects').toList()..sort((a, b) {
      final left = a['sort_order'] as int?, right = b['sort_order'] as int?;
      if (left == right) {
        return (a['name'] as String).compareTo(b['name'] as String);
      }
      if (left == null) return 1;
      if (right == null) return -1;
      return left.compareTo(right);
    });
