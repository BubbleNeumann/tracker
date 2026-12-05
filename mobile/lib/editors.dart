// Keep compatibility with Flutter SDKs before the Material package split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'api_client.dart';
import 'models.dart';
import 'widgets.dart';

Future<bool> editProject(
  BuildContext context,
  ApiClient api,
  Project? project,
) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => NameColorEditor(
        title: project == null ? 'New project' : 'Edit project',
        name: project?.name ?? '',
        color: project?.color ?? '#7cff2e',
        save: (name, color) async {
          if (project == null) {
            await api.createProject(name: name, color: color);
          } else {
            await api.updateProject(project.id, name: name, color: color);
          }
        },
        delete: project == null
            ? null
            : (context) async {
                if (!await confirmDelete(
                  context,
                  'Delete "${project.name}" and all its entries and tags?',
                )) {
                  return false;
                }
                await api.deleteProject(project.id);
                return true;
              },
      ),
    ) ??
    false;

Future<bool> editTag(
  BuildContext context,
  ApiClient api,
  int projectId,
  Tag? tag,
) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => NameColorEditor(
        title: tag == null ? 'New tag' : 'Edit tag',
        name: tag?.name ?? '',
        color: tag?.color ?? '',
        allowEmptyColor: true,
        save: (name, color) async {
          final id =
              tag?.id ??
              (await api.createTag(projectId: projectId, name: name)).id;
          await api.updateTag(id, name: name, color: color);
        },
        delete: tag == null
            ? null
            : (context) async {
                if (!await confirmDelete(
                  context,
                  'Delete tag "${tag.name}"? Entries will be kept.',
                )) {
                  return false;
                }
                await api.deleteTag(tag.id);
                return true;
              },
      ),
    ) ??
    false;

class NameColorEditor extends StatefulWidget {
  const NameColorEditor({
    required this.title,
    required this.name,
    required this.color,
    required this.save,
    this.delete,
    this.allowEmptyColor = false,
    super.key,
  });
  final String title, name, color;
  final bool allowEmptyColor;
  final Future<void> Function(String name, String color) save;
  final Future<bool> Function(BuildContext context)? delete;
  @override
  State<NameColorEditor> createState() => _NameColorEditorState();
}

class _NameColorEditorState extends State<NameColorEditor> {
  late final name = TextEditingController(text: widget.name);
  late final color = TextEditingController(text: widget.color);
  @override
  void dispose() {
    name.dispose();
    color.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SaveDialog(
    title: widget.title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        const SizedBox(height: 12),
        ColorField(controller: color, allowEmpty: widget.allowEmptyColor),
      ],
    ),
    save: () async {
      if (name.text.trim().isEmpty) throw ApiException('Enter a name.');
      if (color.text.isNotEmpty || !widget.allowEmptyColor) {
        validateColor(color.text);
      }
      await widget.save(name.text.trim(), color.text.trim());
    },
    delete: widget.delete == null ? null : () => widget.delete!(context),
  );
}

void validateColor(String color) {
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)) {
    throw ApiException('Use a six-digit color, such as #7cff2e.');
  }
}

class ColorField extends StatefulWidget {
  const ColorField({
    required this.controller,
    this.allowEmpty = false,
    super.key,
  });
  final TextEditingController controller;
  final bool allowEmpty;
  @override
  State<ColorField> createState() => _ColorFieldState();
}

class _ColorFieldState extends State<ColorField> {
  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextField(
        controller: widget.controller,
        decoration: InputDecoration(
          labelText: 'Color (#RRGGBB)',
          suffixIcon: widget.allowEmpty
              ? IconButton(
                  tooltip: 'No color',
                  onPressed: () => setState(() => widget.controller.clear()),
                  icon: const Icon(Icons.format_color_reset),
                )
              : null,
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final color in [
            '#7cff2e',
            '#4a9eff',
            '#8a7dff',
            '#ff2e6d',
            '#ff9f3f',
            '#ffe14d',
          ])
            Semantics(
              label: 'Color $color',
              button: true,
              child: InkWell(
                onTap: () => setState(() => widget.controller.text = color),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: trackerColor(color),
                    shape: BoxShape.circle,
                    border: widget.controller.text == color
                        ? Border.all(color: Colors.white, width: 3)
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );
}

class EntryEditor extends StatefulWidget {
  const EntryEditor({
    required this.api,
    required this.projects,
    required this.projectId,
    this.entry,
    super.key,
  });
  final ApiClient api;
  final List<Project> projects;
  final int projectId;
  final Entry? entry;
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor> {
  late final title = TextEditingController(text: widget.entry?.title);
  final newTag = TextEditingController();
  late int projectId = widget.entry?.projectId ?? widget.projectId;
  late Set<String> selected = {...?widget.entry?.tags};
  List<Tag> tags = [];
  String? tagError;
  late String start =
      widget.entry?.startTime ??
      widget.api.serverNow
          .subtract(const Duration(hours: 1))
          .toUtc()
          .toIso8601String();
  late String? end = widget.entry == null
      ? widget.api.serverNow.toUtc().toIso8601String()
      : widget.entry!.endTime;
  @override
  void initState() {
    super.initState();
    loadTags();
  }

  Future<void> loadTags() async {
    final id = projectId;
    try {
      final result = await widget.api.tags(id);
      if (mounted && projectId == id) {
        setState(() {
          tags = result;
          tagError = null;
        });
      }
    } catch (e) {
      if (mounted && projectId == id) setState(() => tagError = '$e');
    }
  }

  @override
  void dispose() {
    title.dispose();
    newTag.dispose();
    super.dispose();
  }

  Future<String?> pickTime(String original) async {
    final value = DateTime.parse(original).toLocal();
    final date = await showDatePicker(
      context: context,
      initialDate: value,
      firstDate: DateTime(1970),
      lastDate: DateTime(2200),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
    );
    if (time == null) return null;
    return DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
      value.second,
      value.millisecond,
    ).toUtc().toIso8601String();
  }

  void addTag() {
    final name = newTag.text.trim();
    if (name.isNotEmpty) {
      setState(() {
        selected.add(name);
        newTag.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) => SaveDialog(
    title: widget.entry == null ? 'Add entry' : 'Edit entry',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LabeledField(
          label: 'Title',
          child: TextField(controller: title),
        ),
        const SizedBox(height: 16),
        LabeledField(
          label: 'Project',
          child: DropdownButtonFormField<int>(
            initialValue: projectId,
            isExpanded: true,
            items: [
              for (final project in widget.projects)
                DropdownMenuItem(value: project.id, child: Text(project.name)),
            ],
            onChanged: (id) {
              if (id != null) {
                setState(() {
                  projectId = id;
                  tags = [];
                  selected = {};
                });
                loadTags();
              }
            },
          ),
        ),
        if (widget.entry?.endTime != null || widget.entry == null) ...[
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () async {
              final value = await pickTime(start);
              if (mounted && value != null) {
                setState(() => start = value);
              }
            },
            child: Text(
              'Start: ${dateKey(DateTime.parse(start).toLocal())} ${timeLabel(start)}',
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () async {
              final value = await pickTime(end!);
              if (mounted && value != null) setState(() => end = value);
            },
            child: Text(
              'End: ${dateKey(DateTime.parse(end!).toLocal())} ${timeLabel(end!)}',
            ),
          ),
        ],
        const SizedBox(height: 16),
        const Text(
          'Tags',
          style: TextStyle(fontSize: 13, color: Color(0xffaaaaaa)),
        ),
        const SizedBox(height: 6),
        if (tagError != null)
          TextButton(
            onPressed: loadTags,
            child: Text('$tagError Tap to retry.'),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in {...tags.map((t) => t.name), ...selected})
              FilterChip(
                label: Text(name),
                selected: selected.contains(name),
                onSelected: (value) => setState(
                  () => value ? selected.add(name) : selected.remove(name),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        LabeledField(
          label: 'New tag',
          child: TextField(
            controller: newTag,
            onSubmitted: (_) => addTag(),
            decoration: InputDecoration(
              suffixIcon: IconButton(
                tooltip: 'Add tag',
                icon: const Icon(Icons.add),
                onPressed: addTag,
              ),
            ),
          ),
        ),
      ],
    ),
    save: () async {
      addTag();
      if (end != null && !DateTime.parse(end!).isAfter(DateTime.parse(start))) {
        throw ApiException('End time must be after start time.');
      }
      if (widget.entry == null) {
        await widget.api.createEntry(
          title: title.text.trim(),
          projectId: projectId,
          startTime: start,
          endTime: end!,
          tags: selected.toList(),
        );
      } else {
        await widget.api.updateEntry(widget.entry!.id, {
          'title': title.text.trim().isEmpty ? 'Untitled' : title.text.trim(),
          'project_id': projectId,
          'tags': selected.toList(),
          // Original strings (including seconds/offset) survive untouched edits.
          if (start != widget.entry!.startTime) 'start_time': start,
          if (end != widget.entry!.endTime) 'end_time': end,
        });
      }
    },
  );
}
