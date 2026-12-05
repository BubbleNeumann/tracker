class AuthTokens {
  const AuthTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.accessExpiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final int accessExpiresAt;

  factory AuthTokens.fromJson(Map<String, dynamic> json) => AuthTokens(
    accessToken: json['access_token'] as String,
    refreshToken: json['refresh_token'] as String,
    accessExpiresAt: json['access_expires_at'] as int,
  );
}

class Project {
  const Project({required this.id, required this.name, required this.color});

  final int id;
  final String name;
  final String color;

  factory Project.fromJson(Map<String, dynamic> json) => Project(
    id: json['id'] as int,
    name: json['name'] as String,
    color: json['color'] as String,
  );
}

class Tag {
  const Tag({required this.id, required this.name, this.color});

  final int id;
  final String name;
  final String? color;

  factory Tag.fromJson(Map<String, dynamic> json) => Tag(
    id: json['id'] as int,
    name: json['name'] as String,
    color: json['color'] as String?,
  );
}

class Entry {
  const Entry({
    required this.id,
    required this.title,
    required this.startTime,
    required this.endTime,
    required this.projectId,
    required this.pausedAt,
    required this.pausedSeconds,
    required this.tags,
  });

  final int id;
  final String title;
  final String startTime;
  final String? endTime;
  final int projectId;
  final String? pausedAt;
  final double pausedSeconds;
  final List<String> tags;

  double durationSeconds(DateTime now) {
    final endpoint = endTime ?? pausedAt;
    final end = endpoint == null ? now : DateTime.parse(endpoint);
    return (end.difference(DateTime.parse(startTime)).inMilliseconds / 1000 -
            pausedSeconds)
        .clamp(0, double.infinity);
  }

  factory Entry.fromJson(Map<String, dynamic> json) => Entry(
    id: json['id'] as int,
    title: json['title'] as String,
    startTime: json['start_time'] as String,
    endTime: json['end_time'] as String?,
    projectId: json['project_id'] as int,
    pausedAt: json['paused_at'] as String?,
    pausedSeconds: (json['paused_seconds'] as num).toDouble(),
    tags: (json['tags'] as List<dynamic>).cast<String>(),
  );
}

class StatsSummary {
  const StatsSummary({
    required this.totalSeconds,
    required this.sessions,
    required this.longestSeconds,
    required this.longestLabel,
  });

  final double totalSeconds;
  final int sessions;
  final double longestSeconds;
  final String? longestLabel;

  factory StatsSummary.fromJson(Map<String, dynamic> json) => StatsSummary(
    totalSeconds: (json['total_seconds'] as num).toDouble(),
    sessions: json['sessions'] as int,
    longestSeconds: (json['longest_seconds'] as num).toDouble(),
    longestLabel: json['longest_label'] as String?,
  );
}

class DailyStat {
  const DailyStat({required this.date, required this.seconds});

  final String date;
  final double seconds;

  factory DailyStat.fromJson(Map<String, dynamic> json) => DailyStat(
    date: json['date'] as String,
    seconds: (json['seconds'] as num).toDouble(),
  );
}

class TagStat {
  const TagStat({
    required this.tag,
    required this.projectId,
    required this.projectName,
    required this.projectColor,
    required this.seconds,
  });

  final String tag;
  final int projectId;
  final String projectName;
  final String projectColor;
  final double seconds;

  factory TagStat.fromJson(Map<String, dynamic> json) => TagStat(
    tag: json['tag'] as String,
    projectId: json['project_id'] as int,
    projectName: json['project_name'] as String,
    projectColor: json['project_color'] as String,
    seconds: (json['seconds'] as num).toDouble(),
  );
}
