import 'dart:math' as math;
// Keep compatibility with Flutter SDKs before the Material package split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'models.dart';
import 'widgets.dart';

class StatisticsView extends StatefulWidget {
  const StatisticsView({
    required this.summary,
    required this.daily,
    required this.tags,
    super.key,
  });
  final StatsSummary summary;
  final List<DailyStat> daily;
  final List<TagStat> tags;
  @override
  State<StatisticsView> createState() => _StatisticsViewState();
}

class _StatisticsViewState extends State<StatisticsView> {
  int year = DateTime.now().year;
  final calendarScroll = ScrollController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => centerToday());
  }

  @override
  void dispose() {
    calendarScroll.dispose();
    super.dispose();
  }

  void centerToday() {
    if (!mounted || !calendarScroll.hasClients) return;
    final now = DateTime.now();
    final first = DateTime(now.year);
    final week = (now.difference(first).inDays + first.weekday - 1) ~/ 7;
    calendarScroll.jumpTo(
      (week * 18 - calendarScroll.position.viewportDimension / 2).clamp(
        0,
        calendarScroll.position.maxScrollExtent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final days = {for (final day in widget.daily) day.date: day.seconds};
    final today = DateTime.now();
    final chartDays = List.generate(
      30,
      (i) => DateTime(today.year, today.month, today.day - 29 + i),
    );
    final chartMax = chartDays.fold<double>(
      1,
      (m, d) => math.max(m, days[dateKey(d)] ?? 0),
    );
    final tagMax = widget.tags.fold<double>(
      1,
      (m, t) => math.max(m, t.seconds),
    );
    final heatMax = widget.daily.fold<double>(
      1,
      (m, d) => math.max(m, d.seconds),
    );
    final first = DateTime(year);
    final monday = first.subtract(Duration(days: first.weekday - 1));
    final weeks = (DateTime(year + 1).difference(monday).inDays / 7).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Wrap(
            spacing: 32,
            runSpacing: 20,
            children: [
              metric('Total time', durationLabel(summary.totalSeconds)),
              metric('Sessions', '${summary.sessions}'),
              metric(
                'Longest session',
                durationLabel(summary.longestSeconds),
                summary.longestLabel,
              ),
            ],
          ),
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Time per tag',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              if (widget.tags.isEmpty) const Text('No tagged time yet.'),
              for (final tag in widget.tags)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text('${tag.tag} · ${tag.projectName}'),
                          ),
                          Text(durationLabel(tag.seconds)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      LinearProgressIndicator(
                        value: tag.seconds / tagMax,
                        color: trackerColor(tag.projectColor),
                        minHeight: 6,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Daily activity · last 30 days',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 140,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final day in chartDays)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${dateKey(day)}: ${durationLabel(days[dateKey(day)] ?? 0)}',
                          triggerMode: TooltipTriggerMode.tap,
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            height: math.max(
                              2,
                              140 * (days[dateKey(day)] ?? 0) / chartMax,
                            ),
                            color: (days[dateKey(day)] ?? 0) > 0
                                ? green
                                : const Color(0xff444444),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(dateKey(chartDays.first)), const Text('Today')],
              ),
            ],
          ),
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Calendar · $year',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Previous year',
                        onPressed: () => setState(() => year--),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => year = DateTime.now().year);
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => centerToday(),
                          );
                        },
                        child: const Text('Today'),
                      ),
                      IconButton(
                        tooltip: 'Next year',
                        onPressed: () => setState(() => year++),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ],
              ),
              SingleChildScrollView(
                controller: calendarScroll,
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        const SizedBox(height: 24),
                        for (final label in ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                          SizedBox(
                            width: 20,
                            height: 18,
                            child: Text(
                              label,
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                      ],
                    ),
                    for (int w = 0; w < weeks; w++)
                      Column(
                        children: [
                          SizedBox(
                            height: 24,
                            width: 18,
                            child: monthLabel(
                              monday.add(Duration(days: w * 7)),
                            ),
                          ),
                          for (int d = 0; d < 7; d++)
                            heatCell(
                              monday.add(Duration(days: w * 7 + d)),
                              days,
                              heatMax,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Less  ░ ▒ ▓ █  More · tap a day for its duration',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget monthLabel(DateTime day) => day.day <= 7 && day.year == year
      ? OverflowBox(
          maxWidth: 42,
          alignment: Alignment.centerLeft,
          child: Text(
            const [
              'Jan',
              'Feb',
              'Mar',
              'Apr',
              'May',
              'Jun',
              'Jul',
              'Aug',
              'Sep',
              'Oct',
              'Nov',
              'Dec',
            ][day.month - 1],
            style: const TextStyle(fontSize: 10),
          ),
        )
      : const SizedBox.shrink();
  Widget heatCell(DateTime day, Map<String, double> days, double max) {
    final seconds = days[dateKey(day)] ?? 0;
    final level = seconds == 0 ? 0 : (seconds / max * 4).ceil().clamp(1, 4);
    return Tooltip(
      message: '${dateKey(day)}: ${durationLabel(seconds)}',
      triggerMode: TooltipTriggerMode.tap,
      child: Container(
        width: 15,
        height: 15,
        margin: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(2),
          color: day.year != year
              ? Colors.transparent
              : const [
                  Color(0xff333333),
                  Color(0xff2c4413),
                  Color(0xff3d6019),
                  Color(0xff5a9420),
                  green,
                ][level],
        ),
      ),
    );
  }

  Widget metric(String title, String value, [String? detail]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: const TextStyle(color: Colors.grey)),
      Text(
        value,
        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
      ),
      if (detail != null) Text(detail),
    ],
  );
}
