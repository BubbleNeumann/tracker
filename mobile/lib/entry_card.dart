// Keep compatibility with Flutter SDKs before the Material package split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'models.dart';
import 'widgets.dart';

class EntryCard extends StatelessWidget {
  const EntryCard({
    required this.entry,
    required this.now,
    required this.tagColors,
    this.projectName,
    this.onEdit,
    this.onContinue,
    this.onDelete,
    super.key,
  });

  final Entry entry;
  final DateTime now;
  final Map<String, String?> tagColors;
  final String? projectName;
  final VoidCallback? onEdit, onContinue, onDelete;

  Widget entryTag(String name) {
    final color = trackerColor(tagColors[name]);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        border: Border.all(color: color.withValues(alpha: .5)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        name,
        style: TextStyle(color: color, fontSize: 10, height: 1.2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onEdit,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                const SizedBox(height: 5),
                // One paragraph aligns both typefaces on the same baseline.
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: entryDurationLabel(entry.durationSeconds(now)),
                        style: const TextStyle(
                          fontFamily: 'Tracker Mono',
                          fontWeight: FontWeight.w600,
                          color: Color(0xffeeeeee),
                        ),
                      ),
                      TextSpan(
                        text:
                            '   ${timeLabel(entry.startTime)} – ${timeLabel(entry.endTime!)}',
                      ),
                      if (projectName != null)
                        TextSpan(text: ' · $projectName'),
                      for (final tag in entry.tags) ...[
                        const TextSpan(text: ' '),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: entryTag(tag),
                        ),
                      ],
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.3,
                    color: Color(0xffaaaaaa),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            tooltip: 'Continue entry',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            padding: EdgeInsets.zero,
            icon: const Icon(
              Icons.play_arrow_outlined,
              size: 18,
              color: Color(0xff999999),
            ),
            onPressed: onContinue,
          ),
          IconButton(
            tooltip: 'Delete entry',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.close, size: 18, color: Color(0xff999999)),
            onPressed: onDelete,
          ),
        ],
      ),
    ),
  );
}
