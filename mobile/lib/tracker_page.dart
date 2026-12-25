import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
// Keep compatibility with Flutter SDKs before the Material package split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'api_client.dart';
import 'app_session.dart';
import 'editors.dart';
import 'entry_card.dart';
import 'models.dart';
import 'statistics_view.dart';
import 'widgets.dart';
import 'offline_client.dart';
import 'sync_status.dart';

class TrackerPage extends StatefulWidget {
  const TrackerPage({required this.session, super.key});
  final AppSession session;
  @override
  State<TrackerPage> createState() => _TrackerPageState();
}

class _TrackerPageState extends State<TrackerPage> with WidgetsBindingObserver {
  ApiClient get api => widget.session.api;
  List<Project> projects = [];
  List<Entry> entries = [], running = [];
  List<Tag> tags = [];
  List<DailyStat> daily = [];
  List<TagStat> byTag = [];
  StatsSummary? summary;
  int? selectedProject;
  bool allProjects = false, statistics = false, busy = false, loading = true;
  bool projectHovered = false;
  bool _editing = false, _refreshing = false;
  bool _hasMore = false, _paging = false;
  bool _foreground = true, _pageRequested = false;
  int? _version;
  int _generation = 0;
  final _ticks = ValueNotifier<int>(0);
  String? error;
  final title = TextEditingController();
  final titleFocus = FocusNode();
  final selectedTags = <String>{};
  late final Timer ticker, poll;

  @override
  void initState() {
    super.initState();
    titleFocus.addListener(updateTitleFocus);
    WidgetsBinding.instance.addObserver(this);
    if (api case final OfflineClient offline) {
      offline.dataChanged.addListener(offlineChanged);
      // Let the first populated frame paint before preparing the sync batch.
      reload().whenComplete(() {
        if (!mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _foreground) offline.startSyncing();
        });
      });
    } else {
      reload();
    }
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && running.any((entry) => entry.pausedAt == null)) {
        _ticks.value++;
      }
    });
    poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (api is! OfflineClient &&
          !_editing &&
          !busy &&
          !_refreshing &&
          !_paging) {
        reload(polling: true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (api case final OfflineClient offline) {
      if (state == AppLifecycleState.resumed) {
        offline.startSyncing();
      } else {
        offline.stopSyncing();
      }
    }
    if (state == AppLifecycleState.resumed && !_editing) reload();
  }

  @override
  void dispose() {
    if (api case final OfflineClient offline) {
      offline.dataChanged.removeListener(offlineChanged);
      offline.stopSyncing();
    }
    titleFocus.removeListener(updateTitleFocus);
    titleFocus.dispose();
    ticker.cancel();
    _ticks.dispose();
    poll.cancel();
    title.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void updateTitleFocus() => setState(() {});

  void offlineChanged() {
    if (!mounted) return;
    final offline = api as OfflineClient;
    selectedProject =
        offline.projectRemapping[selectedProject] ?? selectedProject;
    reload();
  }

  Future<void> refresh() async {
    if (api case final OfflineClient offline) await offline.sync();
    await reload();
  }

  Future<void> reload({bool polling = false}) async {
    if (!mounted) return;
    // User actions supersede slow background requests, including tab changes.
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;
    var unchanged = false;
    _refreshing = true;
    _paging = false;
    try {
      final core = await api.overview(
        since: polling && error == null ? _version : null,
      );
      if (!current()) return;
      if (core == null) {
        unchanged = true;
        return;
      }
      final loadedProjects = core.projects;
      final timers = core.running;
      final id = loadedProjects.any((p) => p.id == selectedProject)
          ? selectedProject
          : loadedProjects.firstOrNull?.id;
      final filter = allProjects ? null : id;
      setState(() {
        if (id != selectedProject) {
          entries = [];
          tags = [];
          selectedTags.clear();
          summary = null;
          title.clear();
        }
        projects = loadedProjects;
        selectedProject = id;
        running = timers;
        error = null;
        loading = false;
      });
      if (statistics) {
        final data = await api.statistics(projectId: filter);
        if (!current()) return;
        setState(() {
          summary = data.summary;
          daily = data.daily;
          byTag = data.byTag;
        });
      } else if (id != null) {
        await Future.wait([
          api.tags(id).then((loaded) {
            if (!current()) return;
            setState(() {
              tags = loaded;
              selectedTags.removeWhere(
                (name) => !tags.any((tag) => tag.name == name),
              );
            });
          }),
          api.history(projectId: filter, minimum: entries.length).then((page) {
            if (!current()) return;
            setState(() {
              entries = page.rows;
              _hasMore = page.more;
            });
          }),
        ]);
      }
      if (current()) _version = core.version;
    } catch (e) {
      if (current()) {
        setState(() {
          error = '$e';
          loading = false;
        });
      }
    } finally {
      if (current()) {
        _refreshing = false;
        if (_pageRequested || (!unchanged && entries.isEmpty)) setState(() {});
        _pageRequested = false;
      }
    }
  }

  Future<void> loadMore() async {
    if (_refreshing) {
      _pageRequested = true;
      return;
    }
    if (!mounted ||
        _paging ||
        !_hasMore ||
        statistics ||
        entries.isEmpty ||
        error != null ||
        busy) {
      return;
    }
    final generation = _generation;
    _paging = true;
    try {
      final page = await api.history(
        projectId: allProjects ? null : selectedProject,
        before: entries.last,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        final ids = entries.map((entry) => entry.id).toSet();
        entries = [...entries, ...page.rows.where((row) => ids.add(row.id))];
        _hasMore = page.more;
      });
    } catch (e) {
      if (mounted && generation == _generation) setState(() => error = '$e');
    } finally {
      if (generation == _generation) _paging = false;
    }
  }

  void switchProject(int? id) {
    setState(() {
      allProjects = id == null;
      selectedProject = id ?? selectedProject;
      title.clear();
      selectedTags.clear();
      entries = [];
      tags = [];
      summary = null;
      loading = true;
    });
    reload();
  }

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      await reload();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> editor(Future<dynamic> Function() open) async {
    if (_editing || busy) return;
    _editing = true;
    try {
      await open();
    } finally {
      _editing = false;
      await reload();
    }
  }

  Future<void> editEntry(Entry? entry) => editor(
    () => showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EntryEditor(
        api: api,
        projects: projects,
        projectId: selectedProject!,
        entry: entry,
      ),
    ),
  );
  String projectName(int id) =>
      projects.where((p) => p.id == id).firstOrNull?.name ?? 'Project';
  Color projectColor(int id) =>
      trackerColor(projects.where((p) => p.id == id).firstOrNull?.color);

  @override
  Widget build(BuildContext context) {
    final current = running
        .where((e) => e.projectId == selectedProject)
        .firstOrNull;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              if (constraints.maxWidth > 940) ...[
                Positioned(
                  left: 0,
                  bottom: 0,
                  child: ExcludeSemantics(
                    child: Image.asset(
                      'assets/bush_left.webp',
                      width: ((constraints.maxWidth - 700) / 2).clamp(0, 265),
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: ExcludeSemantics(
                    child: Image.asset(
                      'assets/bush_right.webp',
                      width: ((constraints.maxWidth - 700) / 2).clamp(0, 188),
                    ),
                  ),
                ),
              ],
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 736),
                  child: RefreshIndicator(
                    onRefresh: refresh,
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        0,
                        constraints.maxWidth < 600 ? 20 : 32,
                        0,
                        constraints.maxWidth <= 940 ? 0 : 20,
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: projectMenu(),
                                    ),
                                  ),
                                  if (api case final OfflineClient offline)
                                    SyncStatus(
                                      client: offline,
                                      session: widget.session,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Container(
                                decoration: const BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      color: Color(0xff444444),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    tab('Timer', false),
                                    const SizedBox(width: 20),
                                    tab('Statistics', true),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              if (busy ||
                                  loading ||
                                  (statistics &&
                                      summary == null &&
                                      _refreshing))
                                const LinearProgressIndicator(),
                              if (error != null)
                                Panel(
                                  child: Column(
                                    children: [
                                      Text(error!),
                                      TextButton(
                                        onPressed: reload,
                                        child: const Text('Try again'),
                                      ),
                                    ],
                                  ),
                                ),
                              if (projects.isEmpty && !loading && error == null)
                                Panel(
                                  child: Column(
                                    children: [
                                      const Text(
                                        'Create a project to start tracking.',
                                      ),
                                      FilledButton(
                                        onPressed: () => editor(
                                          () => editProject(context, api, null),
                                        ),
                                        child: const Text('New project'),
                                      ),
                                    ],
                                  ),
                                ),
                              if (statistics && summary != null)
                                StatisticsView(
                                  summary: summary!,
                                  daily: daily,
                                  tags: byTag,
                                ),
                              if (!statistics) ...[
                                if (selectedProject != null &&
                                    !allProjects &&
                                    !loading) ...[
                                  if (current != null)
                                    runningPanel(current)
                                  else
                                    startPanel(),
                                ],
                              ],
                            ],
                          ),
                        ),
                        if (!statistics) ...[
                          for (final section in entryList())
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: section,
                            ),
                          if (_hasMore && entries.isNotEmpty && error == null)
                            Builder(
                              builder: (context) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (context.mounted) loadMore();
                                });
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: LinearProgressIndicator(),
                                );
                              },
                            ),
                        ],
                        if (constraints.maxWidth <= 940)
                          ExcludeSemantics(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Image.asset(
                                  'assets/bush_left.webp',
                                  height: 100,
                                ),
                                Image.asset(
                                  'assets/bush_right.webp',
                                  height: 100,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (kIsWeb && constraints.maxWidth >= 1000 && running.isNotEmpty)
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 280,
                      maxHeight: constraints.maxHeight * .4,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final entry in running) miniTimer(entry),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget clockLabel(Entry entry, TextStyle style) =>
      ValueListenableBuilder<int>(
        valueListenable: _ticks,
        builder: (_, tick, child) => Text(
          durationLabel(entry.durationSeconds(api.serverNow)),
          style: style,
        ),
      );

  Widget miniTimer(Entry entry) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Material(
      color: const Color(0xff262626),
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: Color(0xff444444)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: busy
            ? null
            : () {
                setState(() => statistics = false);
                switchProject(entry.projectId);
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                entry.pausedAt == null ? Icons.circle : Icons.pause,
                size: 8,
                color: projectColor(entry.projectId),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  projectName(entry.projectId),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 6),
              clockLabel(
                entry,
                TextStyle(
                  fontFamily: 'Tracker Mono',
                  fontSize: 12,
                  color: entry.pausedAt == null ? green : Colors.grey,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget timerGlow(Entry entry, Color color, Widget child) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      boxShadow: entry.pausedAt == null
          ? [
              BoxShadow(
                color: color.withValues(alpha: .15),
                blurRadius: 14,
                // Keep the halo out of the outlined Pause button's interior.
                blurStyle: BlurStyle.outer,
              ),
            ]
          : null,
    ),
    child: child,
  );

  Widget projectMenu() => PopupMenuButton<String>(
    tooltip: 'Project options',
    enabled: !busy,
    position: PopupMenuPosition.under,
    offset: const Offset(0, 10),
    color: const Color(0xff262626),
    surfaceTintColor: Colors.transparent,
    elevation: 8,
    menuPadding: const EdgeInsets.symmetric(vertical: 0),
    constraints: const BoxConstraints.tightFor(width: 220),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: Color(0xff444444)),
    ),
    onSelected: (action) {
      if (action == 'all') switchProject(null);
      if (action.startsWith('project:')) {
        switchProject(int.parse(action.substring(8)));
      }
      if (action == 'new') editor(() => editProject(context, api, null));
      if (action.startsWith('edit:')) {
        editor(
          () => editProject(
            context,
            api,
            projects.firstWhere((p) => p.id == int.parse(action.substring(5))),
          ),
        );
      }
      if (action == 'entry') editEntry(null);
      if (action == 'refresh') refresh();
      if (action == 'logout') perform(widget.session.signOut);
    },
    itemBuilder: (_) => [
      for (final project in projects)
        PopupMenuItem(
          value: 'project:${project.id}',
          height: 39,
          padding: const EdgeInsets.only(left: 14, right: 6),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: trackerColor(project.color),
                  boxShadow: [
                    BoxShadow(
                      color: trackerColor(project.color).withValues(alpha: .5),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  project.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              IconButton(
                tooltip: 'Edit project',
                constraints: const BoxConstraints(minWidth: 32, minHeight: 39),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 15,
                  color: Color(0xff999999),
                ),
                onPressed: () => Navigator.pop(context, 'edit:${project.id}'),
              ),
            ],
          ),
        ),
      const PopupMenuDivider(height: 1),
      PopupMenuItem(
        value: 'new',
        height: 40,
        padding: const EdgeInsets.only(left: 14, right: 6),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                '+ New Project',
                style: TextStyle(fontSize: 14, color: Color(0xffaaaaaa)),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'More options',
              padding: EdgeInsets.zero,
              iconSize: 16,
              icon: const Icon(Icons.more_horiz, color: Color(0xff999999)),
              onSelected: (action) => Navigator.pop(context, action),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'all', child: Text('All projects')),
                if (selectedProject != null && !allProjects)
                  const PopupMenuItem(value: 'entry', child: Text('Add entry')),
                const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
                if (widget.session.authenticationRequired)
                  const PopupMenuItem(value: 'logout', child: Text('Log out')),
              ],
            ),
          ],
        ),
      ),
    ],
    child: MouseRegion(
      onEnter: (_) => setState(() => projectHovered = true),
      onExit: (_) => setState(() => projectHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: projectHovered ? const Color(0xff262626) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: allProjects || selectedProject == null
                    ? green
                    : projectColor(selectedProject!),
                boxShadow: [
                  BoxShadow(
                    color:
                        (allProjects || selectedProject == null
                                ? green
                                : projectColor(selectedProject!))
                            .withValues(alpha: .5),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                allProjects
                    ? 'All projects'
                    : selectedProject == null
                    ? 'No project'
                    : projectName(selectedProject!),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_drop_down, size: 12, color: Colors.grey),
          ],
        ),
      ),
    ),
  );

  Widget tab(String text, bool value) => InkWell(
    hoverColor: Colors.transparent,
    onTap: () {
      if (statistics == value) return;
      setState(() {
        statistics = value;
        entries = [];
        tags = [];
        summary = null;
      });
      reload();
    },
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: value == statistics ? green : Colors.transparent,
            width: 2,
          ),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: value == statistics ? green : const Color(0xffaaaaaa),
        ),
      ),
    ),
  );
  Widget runningPanel(Entry entry) => Panel(
    borderColor: entry.pausedAt == null ? green : null,
    glow: entry.pausedAt == null,
    child: Column(
      children: [
        TextButton(
          onPressed: busy ? null : () => editEntry(entry),
          child: Text(
            entry.title,
            style: const TextStyle(fontSize: 15, color: Color(0xffaaaaaa)),
          ),
        ),
        if (entry.pausedAt != null)
          const Text('Paused', style: TextStyle(color: Colors.grey)),
        FittedBox(
          child: clockLabel(
            entry,
            TextStyle(
              fontSize: 56,
              fontWeight: FontWeight.w700,
              color: entry.pausedAt == null ? green : Colors.grey,
              shadows: entry.pausedAt == null
                  ? [
                      Shadow(
                        color: green.withValues(alpha: .28),
                        blurRadius: 16,
                      ),
                    ]
                  : null,
              fontFamily: 'Tracker Mono',
            ),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final tag in entry.tags) tagBadge(tag)],
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            timerGlow(
              entry,
              green,
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xff262626),
                  disabledBackgroundColor: const Color(0xff262626),
                  side: const BorderSide(color: green),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: 'Tracker Sans',
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 36,
                    vertical: 14,
                  ),
                ),
                onPressed: busy
                    ? null
                    : () => perform(() async {
                        if (entry.pausedAt == null) {
                          await api.pauseTimer(entry.projectId);
                        } else {
                          await api.resumeTimer(entry.projectId);
                        }
                      }),
                child: Text(entry.pausedAt == null ? 'Pause' : 'Resume'),
              ),
            ),
            timerGlow(
              entry,
              red,
              FilledButton(
                style: FilledButton.styleFrom(
                  textStyle: const TextStyle(
                    fontFamily: 'Tracker Sans',
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 48,
                    vertical: 14,
                  ),
                  backgroundColor: red,
                  foregroundColor: Colors.white,
                ),
                onPressed: busy
                    ? null
                    : () => perform(() async {
                        await api.stopTimer(entry.projectId);
                        title.clear();
                        selectedTags.clear();
                      }),
                child: const Text('Stop'),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  Widget startPanel() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: title,
                focusNode: titleFocus,
                enabled: !busy,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: titleFocus.hasFocus
                      ? null
                      : 'Set a title to your timer',
                  hintFadeDuration: Duration.zero,
                ),
                onSubmitted: (_) => start(),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: busy ? null : start,
              child: const Text('Start'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final tag in tags) tagSelector(tag),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: busy
                  ? null
                  : () => editor(
                      () => editTag(context, api, selectedProject!, null),
                    ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xff444444)),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Text(
                  '+ New tag',
                  style: TextStyle(fontSize: 13, color: Color(0xffaaaaaa)),
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget tagSelector(Tag tag) {
    final selected = selectedTags.contains(tag.name);
    final color = trackerColor(tag.color);
    return Container(
      decoration: BoxDecoration(
        color: selected ? color : Colors.transparent,
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: busy
                ? null
                : () => setState(() {
                    selected
                        ? selectedTags.remove(tag.name)
                        : selectedTags.add(tag.name);
                  }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 5, 6, 5),
              child: Text(
                tag.name,
                style: TextStyle(
                  fontSize: 13,
                  color: selected ? Colors.black : color,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Edit tag',
            onPressed: busy
                ? null
                : () => editor(
                    () => editTag(context, api, selectedProject!, tag),
                  ),
            padding: const EdgeInsets.only(right: 12, left: 2),
            constraints: const BoxConstraints(minHeight: 28, minWidth: 26),
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.edit_outlined,
              size: 14,
              color: selected ? Colors.black54 : const Color(0xffaaaaaa),
            ),
          ),
        ],
      ),
    );
  }

  Widget tagBadge(String name) {
    final color = trackerColor(
      tags.where((t) => t.name == name).firstOrNull?.color,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        name,
        style: TextStyle(fontSize: 12, height: 1.2, color: color),
      ),
    );
  }

  Future<void> start() => perform(() async {
    await api.startTimer(
      title: title.text.trim().isEmpty ? 'Untitled' : title.text.trim(),
      projectId: selectedProject!,
      tags: selectedTags.toList(),
    );
    title.clear();
    selectedTags.clear();
  });
  List<Widget> entryList() {
    if (entries.isEmpty && !loading && _refreshing) {
      return [
        const Padding(
          padding: EdgeInsets.all(16),
          child: LinearProgressIndicator(),
        ),
      ];
    }
    if (entries.isEmpty && !loading && !_refreshing && error == null) {
      return [
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: Text('No entries yet.')),
        ),
      ];
    }
    final now = api.serverNow;
    final tagColors = {for (final tag in tags) tag.name: tag.color};
    final groups = <String, List<Entry>>{};
    for (final entry in entries) {
      groups
          .putIfAbsent(
            dateKey(DateTime.parse(entry.startTime).toLocal()),
            () => [],
          )
          .add(entry);
    }
    return [
      for (final day in groups.entries)
        Builder(
          builder: (_) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        dayLabel(DateTime.parse(day.key)),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      durationLabel(
                        day.value.fold<double>(
                          0,
                          (sum, e) => sum + e.durationSeconds(now),
                        ),
                      ),
                      style: const TextStyle(
                        fontSize: 16,
                        color: Color(0xffaaaaaa),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: const Color(0xff262626),
                  border: Border.all(color: const Color(0xff444444)),
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 5,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < day.value.length; i++) ...[
                      if (i > 0)
                        const Divider(
                          height: 1,
                          thickness: 1,
                          color: Color(0xff444444),
                        ),
                      EntryCard(
                        entry: day.value[i],
                        now: now,
                        tagColors: tagColors,
                        projectName: allProjects
                            ? projectName(day.value[i].projectId)
                            : null,
                        onEdit: busy ? null : () => editEntry(day.value[i]),
                        onContinue: busy
                            ? null
                            : () => continueEntry(day.value[i]),
                        onDelete: busy ? null : () => deleteEntry(day.value[i]),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Future<void> continueEntry(Entry entry) => perform(() async {
    if (await api.currentTimer(entry.projectId) != null) {
      await api.stopTimer(entry.projectId);
    }
    await api.startTimer(
      title: entry.title,
      projectId: entry.projectId,
      tags: entry.tags,
    );
  });

  Future<void> deleteEntry(Entry entry) async {
    if (await confirmDelete(context, 'Delete "${entry.title}"?') && mounted) {
      await perform(() => api.deleteEntry(entry.id));
    }
  }
}
