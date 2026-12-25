import 'dart:math' as math;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'models.dart';
import 'widgets.dart';

/// The popup owns its rows while open. A poll must not move a drag target.
class ProjectMenuRows extends PopupMenuEntry<String> {
  const ProjectMenuRows({
    super.key,
    required this.projects,
    required this.save,
  });
  final List<Project> projects;
  final Future<bool> Function(List<int>, List<int>) save;
  static const rowHeight = 44.0;

  @override
  double get height => projects.length * rowHeight;

  @override
  bool represents(String? value) =>
      projects.any((p) => value == 'project:${p.id}');

  @override
  State<ProjectMenuRows> createState() => _ProjectMenuRowsState();
}

class _ProjectMenuRowsState extends State<ProjectMenuRows> {
  late final projects = widget.projects.toList();
  bool saving = false;

  List<int> get ids => projects.map((p) => p.id).toList();

  Future<void> move(int from, int to) async {
    if (saving || from == to) return;
    final previous = ids;
    setState(() {
      saving = true;
      projects.insert(to, projects.removeAt(from));
    });
    final saved = await widget.save(previous, ids);
    if (!mounted) return;
    if (!saved) {
      setState(() {
        projects.setAll(0, widget.projects);
      });
      if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context);
      return;
    }
    setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 252,
    height: math.min(widget.height, MediaQuery.sizeOf(context).height * .55),
    child: ReorderableListView.builder(
      primary: false,
      padding: EdgeInsets.zero,
      itemCount: projects.length,
      itemExtent: ProjectMenuRows.rowHeight,
      buildDefaultDragHandles: false,
      onReorderItem: move,
      proxyDecorator: (child, index, animation) => Material(
        color: const Color(0xff383838),
        elevation: 6,
        borderRadius: BorderRadius.circular(6),
        child: child,
      ),
      itemBuilder: (context, index) {
        final project = projects[index];
        final color = trackerColor(project.color);
        return Row(
          key: ValueKey(project.id),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (projects.length > 1)
              ReorderableDragStartListener(
                index: index,
                enabled: !saving,
                child: MouseRegion(
                  cursor: saving
                      ? SystemMouseCursors.wait
                      : SystemMouseCursors.grab,
                  child: Tooltip(
                    message: 'Drag to reorder ${project.name}',
                    child: const SizedBox(
                      width: 38,
                      height: ProjectMenuRows.rowHeight,
                      child: Icon(
                        Icons.drag_indicator,
                        color: Color(0xffaaaaaa),
                        size: 18,
                      ),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(width: 14),
            Expanded(
              child: InkWell(
                onTap: () => Navigator.pop(context, 'project:${project.id}'),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: color,
                        boxShadow: [
                          BoxShadow(
                            color: color.withValues(alpha: .5),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        project.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Edit project',
              icon: const Icon(
                Icons.edit_outlined,
                size: 16,
                color: Color(0xffaaaaaa),
              ),
              onPressed: () => Navigator.pop(context, 'edit:${project.id}'),
            ),
          ],
        );
      },
    ),
  );
}
