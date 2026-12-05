// Keep compatibility with Flutter SDKs before the Material package split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const green = Color(0xff7cff2e);
const red = Color(0xffff2e6d);
Color trackerColor(String? hex) => Color(
  0xff000000 |
      (int.tryParse((hex ?? '').replaceFirst('#', ''), radix: 16) ?? 0x7cff2e),
);
String durationLabel(num seconds) {
  final value = seconds.floor().clamp(0, 999999999);
  return '${(value ~/ 3600).toString().padLeft(2, '0')}:'
      '${(value ~/ 60 % 60).toString().padLeft(2, '0')}:'
      '${(value % 60).toString().padLeft(2, '0')}';
}

String entryDurationLabel(num seconds) {
  final value = seconds.floor().clamp(0, 999999999);
  final hours = value ~/ 3600;
  final minutes = value ~/ 60 % 60;
  final remainder = value % 60;
  return hours > 0 ? '$hours h $minutes min' : '$minutes min $remainder sec';
}

String dayLabel(DateTime date) {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

String dateKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
String timeLabel(String value) {
  final date = DateTime.parse(value).toLocal();
  return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

/// Keep form labels outside the input so focus never overlays the value.
class LabeledField extends StatelessWidget {
  const LabeledField({required this.label, required this.child, super.key});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(
          label,
          style: const TextStyle(fontSize: 13, color: Color(0xffaaaaaa)),
        ),
      ),
      const SizedBox(height: 6),
      Semantics(label: label, child: child),
    ],
  );
}

class Panel extends StatelessWidget {
  const Panel({
    required this.child,
    this.borderColor,
    this.glow = false,
    super.key,
  });
  final Widget child;
  final Color? borderColor;
  final bool glow;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: const Color(0xff262626),
      border: Border.all(color: borderColor ?? const Color(0xff444444)),
      borderRadius: BorderRadius.circular(8),
      boxShadow: glow
          ? [BoxShadow(color: green.withValues(alpha: .12), blurRadius: 16)]
          : null,
    ),
    child: child,
  );
}

Future<bool> confirmDelete(BuildContext context, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        buttonPadding: const EdgeInsets.only(left: 8),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: red)),
          ),
        ],
      ),
    ) ??
    false;

/// Dialog keeps entered values and displays server validation errors in place.
class SaveDialog extends StatefulWidget {
  const SaveDialog({
    required this.title,
    required this.content,
    required this.save,
    this.delete,
    super.key,
  });
  final String title;
  final Widget content;
  final Future<void> Function() save;
  final Future<bool> Function()? delete;
  @override
  State<SaveDialog> createState() => _SaveDialogState();
}

class _SaveDialogState extends State<SaveDialog> {
  bool busy = false;
  String? error;
  Future<void> run(bool deleting) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final done = deleting
          ? await widget.delete!()
          : await widget.save().then((_) => true);
      if (mounted && done) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      buttonPadding: const EdgeInsets.only(left: 8),
      title: Text(widget.title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AbsorbPointer(absorbing: busy, child: widget.content),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(error!, style: const TextStyle(color: red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.delete != null)
          TextButton(
            onPressed: busy ? null : () => run(true),
            child: const Text('Delete', style: TextStyle(color: red)),
          ),
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: busy ? null : () => run(false),
          child: Text(busy ? 'Saving…' : 'Save'),
        ),
      ],
    ),
  );
}
