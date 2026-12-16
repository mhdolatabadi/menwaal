import 'dart:async';

import 'package:flutter/material.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/app/surfaces.dart';
import 'package:menwaal/app/list_app_bar.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/date_labels.dart';
import 'package:menwaal/features/tasks/application/quick_capture.dart';
import 'package:menwaal/features/labels/application/labels_controller.dart';
import 'package:menwaal/features/tasks/data/quick_parse.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/tasks/application/tasks_controller.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:menwaal/app/motion.dart';
import 'package:menwaal/app/spacing.dart';
import 'package:menwaal/core/text/persian_digits.dart';
import 'package:menwaal/core/widgets/hover_reveal.dart';
import 'package:menwaal/features/tasks/presentation/due_picker.dart';
import 'package:menwaal/features/tasks/presentation/priority_color.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/features/tasks/presentation/board_view.dart';
import 'package:menwaal/features/tasks/presentation/section_dialogs.dart';
import 'package:menwaal/features/tasks/presentation/task_detail_sheet.dart';
import 'package:menwaal/features/tasks/presentation/task_messages.dart';
import 'package:menwaal/features/tasks/presentation/task_tile.dart';

/// Readable width for the task list on wide screens.
enum _TaskSort {
  manual('دستی'),
  due('تاریخ برنامه‌ریزی'),
  deadline('تاریخ ددلاین'),
  priority('اولویت'),
  title('عنوان');

  const _TaskSort(this.label);
  final String label;
}

int _compareDue(Task a, Task b) {
  final first = a.due;
  final second = b.due;
  if (first == null) return second == null ? 0 : 1;
  if (second == null) return -1;
  final dayOrder = first.day.compareTo(second.day);
  if (dayOrder != 0) return dayOrder;
  return (first.localTime ?? first.day).compareTo(
    second.localTime ?? second.day,
  );
}

int _compareDeadline(Task a, Task b) {
  final first = a.deadline;
  final second = b.deadline;
  if (first == null) return second == null ? 0 : 1;
  if (second == null) return -1;
  // Deadlines are date-only ISO strings (YYYY-MM-DD).
  return first.compareTo(second);
}

const _maxListWidth = 760.0;
const _listGutter = Space.gutter - 2;
const _completedBatchSize = 5;

/// A project's tasks, grouped by section, with quick add at the bottom.
class ProjectTasksView extends StatefulWidget {
  const ProjectTasksView({
    super.key,
    required this.project,
    required this.api,
    required this.token,
    required this.moveTargets,
    this.sectionsApi,
    this.showTitle = false,
    this.showQuickCapture = true,
    this.labels,
    this.layouts,
    this.refreshRevision = 0,
    this.listFooter,
  });

  final Project project;
  final TasksApi api;
  final int refreshRevision;
  final Widget? listFooter;

  /// Null where sections are not available.
  final SectionsApi? sectionsApi;
  final String? Function() token;

  /// The projects a task may move to.
  final List<Project> Function() moveTargets;

  /// Shows the project name as the list's heading, where no app bar does.
  final bool showTitle;

  /// The shared mobile FAB replaces the project-specific input dock.
  final bool showQuickCapture;

  /// The account's labels, for the editor and the rows' tags.
  final LabelsController? labels;

  /// Where each project's list or board choice is kept; the secure device
  /// store when null.
  final ProjectLayouts? layouts;

  @override
  State<ProjectTasksView> createState() => _ProjectTasksViewState();
}

/// One row of the open list: a task, or the header of a section.
sealed class _Row {
  const _Row();
}

class _TaskRow extends _Row {
  const _TaskRow(this.task, this.depth);
  final Task task;

  /// 0 for a top-level task, 1 for its subtasks, and so on.
  final int depth;
}

class _HeaderRow extends _Row {
  const _HeaderRow(this.section);
  final Section section;
}

class _ProjectTasksViewState extends State<ProjectTasksView> {
  late final TasksController _tasks = TasksController(
    api: widget.api,
    sectionsApi: widget.sectionsApi,
    token: widget.token,
    projectId: widget.project.id,
  );

  @override
  void initState() {
    super.initState();
    if (!widget.project.isFolder) _tasks.load();
    _layouts.read(widget.project.id).then((layout) {
      if (mounted && layout != _layout) setState(() => _layout = layout);
    });
  }

  late final ProjectLayouts _layouts =
      widget.layouts ?? ProjectLayouts(store: SecureCalendarSettingsStore());
  ProjectLayout _layout = ProjectLayout.list;
  _TaskSort _sort = _TaskSort.manual;
  int _completedLimit = _completedBatchSize;

  Future<void> _setLayout(ProjectLayout layout) async {
    if (!await (_editorKey.currentState?.canLeave() ?? Future.value(true)) ||
        !mounted) {
      return;
    }
    setState(() {
      _layout = layout;
      _editingTask = null;
    });
    _layouts.write(widget.project.id, layout);
  }

  Future<void> _addTaskToBoard(Section? section) async {
    if (section != null) return _addTaskTo(section);
    final title = await askTaskTitle(context, 'بدون بخش');
    if (title != null) await _run(() => _tasks.add(title));
  }

  @override
  void didUpdateWidget(covariant ProjectTasksView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshRevision != widget.refreshRevision) _tasks.load();
  }

  @override
  void dispose() {
    _tasks.dispose();
    super.dispose();
  }

  void _snack(String message, {VoidCallback? undo}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        action: undo == null
            ? null
            : SnackBarAction(label: 'برگرداندن', onPressed: undo),
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (mounted) showTaskError(context, error);
    }
  }

  /// Rows folding away after a check, with what waits on them.
  final _leaving = <String, Completer<void>>{};

  /// Rows just added, which grow in.
  final _entering = <String>{};

  Future<void> _toggle(Task task) => _run(() async {
    final completing = !task.isCompleted;
    if (completing &&
        !Motion.reduced(context) &&
        !_leaving.containsKey(task.id)) {
      final exited = Completer<void>();
      setState(() => _leaving[task.id] = exited);
      await exited.future;
    }
    try {
      await _tasks.setCompleted(task, completing);
    } finally {
      if (mounted && _leaving.remove(task.id) != null) setState(() {});
    }
  });

  Future<void> _delete(Task task) => _run(() async {
    await _tasks.delete(task);
    if (mounted) {
      _snack(
        '«${task.title}» حذف شد.',
        undo: () => _run(() => _tasks.undoDelete(task)),
      );
    }
  });

  Task? _editingTask;
  var _editorKey = GlobalKey<TaskDetailEditorState>();
  final _captureKey = GlobalKey();

  /// Tasks picked for a bulk change; a long press starts picking.
  final _selected = <String>{};

  List<Task> get _selectedTasks => [
    for (final t in _tasks.tasks)
      if (_selected.contains(t.id)) t,
  ];

  void _toggleSelected(Task task) => setState(() {
    if (!_selected.remove(task.id)) _selected.add(task.id);
  });

  Future<void> _rescheduleSelected() async {
    final tasks = _selectedTasks;
    if (tasks.isEmpty) return;
    final dues = {for (final t in tasks) t.due};
    final picked = await showDuePicker(
      context,
      dueOnly: true,
      initial: TaskDates(due: dues.length == 1 ? dues.single : null),
    );
    if (picked == null || !mounted) return;
    await _run(() async {
      await _tasks.reschedule(tasks, picked.due);
      if (!mounted) return;
      setState(_selected.clear);
      _snack('تاریخ ${persianDigits(tasks.length)} کار تغییر کرد.');
    });
  }

  Future<void> _editorResult(TaskSheetResult? result) async {
    final task = _editingTask;
    setState(() => _editingTask = null);
    if (result == TaskSheetResult.deleted && task != null) await _delete(task);
  }

  Future<void> _open(Task task) async {
    if (_editingTask?.id == task.id) return;
    if (!await (_editorKey.currentState?.canLeave() ?? Future.value(true)) ||
        !mounted) {
      return;
    }
    if ((context.size?.width ?? 0) >= 760) {
      setState(() {
        _editorKey = GlobalKey<TaskDetailEditorState>();
        _editingTask = task;
      });
      return;
    }
    final result = await showTaskDetailSheet(
      context,
      controller: _tasks,
      task: task,
      projects: widget.moveTargets(),
      labels: widget.labels,
    );
    if (result == TaskSheetResult.deleted) await _delete(task);
  }

  /// The open list: tasks without a section, then each section's header and
  /// (unless it is collapsed) its tasks, each followed by its subtasks.
  List<_Row> _rows() {
    final Comparator<Task>? compare = switch (_sort) {
      _TaskSort.manual => null,
      _TaskSort.due => _compareDue,
      _TaskSort.deadline => _compareDeadline,
      _TaskSort.priority => (a, b) => a.priority.level.compareTo(
        b.priority.level,
      ),
      _TaskSort.title => (a, b) => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
    };
    return [
      for (final (task, depth) in _tasks.openTree(null, compare: compare))
        _TaskRow(task, depth),
      for (final section in _tasks.sections) ...[
        _HeaderRow(section),
        if (!section.isCollapsed)
          for (final (task, depth) in _tasks.openTree(
            section.id,
            compare: compare,
          ))
            _TaskRow(task, depth),
      ],
    ];
  }

  /// A dropped task joins the section whose header is above it, at the level
  /// of the task above it: as its sibling, or as the first subtask when the
  /// row below is already one of that task's subtasks.
  void _onReorder(List<_Row> rows, int from, int to) {
    final moved = rows[from];
    if (moved is! _TaskRow) return;
    final next = [...rows]..removeAt(from);
    next.insert(to.clamp(0, next.length), moved);
    final at = next.indexOf(moved);
    final above = at > 0 ? next[at - 1] : null;
    final below = at + 1 < next.length ? next[at + 1] : null;
    Task? parent;
    if (above is _TaskRow) {
      parent = below is _TaskRow && below.depth > above.depth
          ? above.task
          : _tasks.openParentOf(above.task);
    }

    Section? section;
    for (var i = at; i >= 0; i--) {
      final row = next[i];
      if (row is _HeaderRow) {
        section = row.section;
        break;
      }
    }
    // The new siblings between that header (or the top) and the next
    // header, in their new order.
    final first = section == null
        ? 0
        : next.indexWhere(
                (r) => r is _HeaderRow && r.section.id == section!.id,
              ) +
              1;
    final ids = <String>[];
    for (var i = first; i < next.length; i++) {
      final row = next[i];
      if (row is _HeaderRow) break;
      if (row is _TaskRow &&
          (row == moved || _tasks.openParentOf(row.task)?.id == parent?.id)) {
        ids.add(row.task.id);
      }
    }
    // A collapsed section's tasks are not on screen; keep them after it.
    if (parent == null && section != null && section.isCollapsed) {
      for (final t in _tasks.openIn(section.id)) {
        if (!ids.contains(t.id)) ids.add(t.id);
      }
    }
    _run(() => _tasks.moveTask(moved.task, section?.id, ids, parent: parent));
  }

  late final _captureSession = QuickCaptureSession(
    api: widget.api,
    sections: widget.sectionsApi,
    labels: widget.labels,
    token: widget.token,
    projects: widget.moveTargets,
    defaultProject: () => widget.project,
  );

  Future<void> _addParsed(
    QuickTask parsed,
    String raw,
    TaskPriority menuPriority,
  ) async {
    final task = await _captureSession.capture(
      parsed,
      raw,
      calendar: CalendarScope.of(context).isJalali ? 'jalali' : 'gregorian',
      menuPriority: menuPriority,
    );
    await _tasks.load();
    if (!mounted) return;
    if (task.projectId != widget.project.id) {
      final target = widget
          .moveTargets()
          .where((p) => p.id == task.projectId)
          .firstOrNull;
      _snack(
        '«${task.title}» به «${target?.displayName ?? 'پروژه'}» اضافه شد.',
      );
    } else {
      setState(() => _entering.add(task.id));
    }
  }

  Future<void> _addSection() async {
    final name = await askSectionName(context, title: 'بخش تازه');
    if (name != null) await _run(() => _tasks.addSection(name));
  }

  Future<void> _addTaskTo(Section section) async {
    final title = await askTaskTitle(context, section.name);
    if (title != null) {
      await _run(() => _tasks.add(title, sectionId: section.id));
    }
  }

  Future<void> _sectionAction(Section section, SectionAction action) async {
    final ordered = _tasks.sections;
    final index = ordered.indexWhere((s) => s.id == section.id);
    switch (action) {
      case SectionAction.rename:
        final name = await askSectionName(
          context,
          title: 'تغییر نام بخش',
          initial: section.name,
        );
        if (name != null) {
          await _run(() => _tasks.renameSection(section, name));
        }
      case SectionAction.moveUp:
        await _run(() => _tasks.moveSection(section, index - 1));
      case SectionAction.moveDown:
        await _run(() => _tasks.moveSection(section, index + 1));
      case SectionAction.delete:
        final choice = await confirmSectionDelete(
          context,
          section,
          taskCount: _tasks.openIn(section.id).length,
        );
        if (choice != null) {
          await _run(
            () => _tasks.deleteSection(
              section,
              deleteTasks: choice == SectionDeleteChoice.withTasks,
            ),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.project.isFolder) return const _FolderNotice();
    return LayoutBuilder(
      builder: (context, constraints) {
        // With a landscape keyboard, reserve no fixed footer: capture and
        // tasks share one scrollable viewport so neither can trap the other.
        final compact = constraints.maxHeight < 240;
        final capture = QuickAddBar(
          key: _captureKey,
          pending: () => _captureSession.hasPendingRecurrence,
          onAdd: (parsed, raw, priority) async {
            try {
              await _addParsed(parsed, raw, priority);
              return true;
            } catch (error) {
              if (mounted) showTaskError(this.context, error);
              return false;
            }
          },
        );
        final task = _editingTask;
        final panelWidth = task == null ? 0.0 : 360.0;
        final taskList = ListenableBuilder(
          listenable: _tasks,
          builder: (context, _) => _list(
            context,
            width: constraints.maxWidth - panelWidth,
            compact: compact,
            capture: compact && widget.showQuickCapture
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.gutter,
                      vertical: Space.md,
                    ),
                    child: capture,
                  )
                : null,
          ),
        );
        final footer =
            widget.listFooter ??
            (!compact && widget.showQuickCapture ? capture : null);
        final list = footer == null
            ? taskList
            : Column(
                children: [
                  Flexible(
                    fit:
                        widget.listFooter != null &&
                            _layout == ProjectLayout.list
                        ? FlexFit.loose
                        : FlexFit.tight,
                    child: taskList,
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        _listGutter,
                        Space.sm,
                        _listGutter,
                        Space.md,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: _maxListWidth - 2 * _listGutter,
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: footer,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: list),
            if (task != null)
              SizedBox(
                width: panelWidth,
                child: TaskDetailEditor(
                  key: _editorKey,
                  controller: _tasks,
                  task: task,
                  projects: widget.moveTargets(),
                  labels: widget.labels,
                  onResult: _editorResult,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _toolbarSurface({required Widget child, bool inset = false}) {
    return inset
        ? SoftWell(
            radius: Soft.controlRadius,
            padding: EdgeInsets.zero,
            child: child,
          )
        : SoftTile(
            radius: 12,
            depth: 3,
            padding: EdgeInsets.zero,
            child: child,
          );
  }

  Widget _taskSurface({required Widget child, Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: Space.sm,
      vertical: Space.xs,
    ),
    child: SoftTile(
      radius: Soft.controlRadius,
      depth: 1.5,
      padding: EdgeInsets.zero,
      color: color,
      child: child,
    ),
  );

  Widget _list(
    BuildContext context, {
    required double width,
    required bool compact,
    Widget? capture,
  }) {
    final theme = Theme.of(context);
    Widget? status;
    if (_tasks.isLoading && _tasks.tasks.isEmpty) {
      status = const Center(child: CircularProgressIndicator());
    } else if (_tasks.error != null && _tasks.tasks.isEmpty) {
      status = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(taskErrorMessage(_tasks.error!)),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _tasks.load,
              icon: const Icon(Icons.refresh),
              label: const Text('تلاش دوباره'),
            ),
          ],
        ),
      );
    }
    final rows = _rows();
    final done = [..._tasks.completedTasks]
      ..sort((a, b) => b.completedAt!.compareTo(a.completedAt!));
    final visibleDone = done.take(_completedLimit).toList();
    final touch = HoverReveal.isTouch(context);
    Widget handle(int index) => HoverReveal(
      child: ReorderableDragStartListener(
        index: index,
        child: Tooltip(
          message: 'جابه‌جا کردن',
          child: SizedBox.square(
            dimension: 48,
            child: Icon(
              Icons.drag_indicator,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
    final sectionsAvailable = widget.sectionsApi != null;
    final sections = _tasks.sections;
    // Content keeps a readable width; the app bar spans the whole
    // column so the list can pass under it.
    final inset = width > _maxListWidth ? (width - _maxListWidth) / 2 : 0.0;
    Widget pad(Widget sliver) => SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      sliver: sliver,
    );
    final openCount = _tasks.openTasks.length;
    final plannedMinutes = _tasks.openTasks.fold<int>(
      0,
      (sum, t) => sum + (t.durationMinutes ?? 0),
    );
    final countText = openCount == 0
        ? 'کار بازی نمانده'
        : plannedMinutes == 0
        ? '${persianDigits(openCount)} کار باز'
        : '${persianDigits(openCount)} کار باز · ${formatDuration(plannedMinutes)}';
    final showingCompleted = _tasks.showCompleted;
    final completedLabel = showingCompleted
        ? 'پنهان کردن انجام‌شده‌ها'
        : 'نمایش انجام‌شده‌ها';
    final completedToggle = Semantics(
      toggled: showingCompleted,
      child: _toolbarSurface(
        inset: showingCompleted,
        child: SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: completedLabel,
            style: Soft.iconButtonStyle,
            icon: Icon(
              showingCompleted
                  ? Icons.check_circle
                  : Icons.check_circle_outline,
            ),
            onPressed: () {
              _completedLimit = _completedBatchSize;
              _run(() => _tasks.setShowCompleted(!showingCompleted));
            },
          ),
        ),
      ),
    );
    final board = _layout == ProjectLayout.board;
    final layoutToggle = _toolbarSurface(
      inset: board,
      child: SizedBox.square(
        dimension: 48,
        child: IconButton(
          key: const ValueKey('layout-toggle'),
          style: Soft.iconButtonStyle,
          tooltip: board ? 'نمایش فهرست' : 'نمایش بورد',
          icon: Icon(
            board ? Icons.view_list_outlined : Icons.view_kanban_outlined,
          ),
          onPressed: () =>
              _setLayout(board ? ProjectLayout.list : ProjectLayout.board),
        ),
      ),
    );
    final actions = [
      layoutToggle,
      if (!board) ...[
        const SizedBox(width: Space.sm),
        completedToggle,
        const SizedBox(width: Space.sm),
        _toolbarSurface(
          inset: _sort != _TaskSort.manual,
          child: SizedBox.square(
            dimension: 48,
            child: PopupMenuButton<_TaskSort>(
              tooltip: 'مرتب‌سازی: ${_sort.label}',
              icon: const Icon(Icons.sort_rounded),
              onSelected: (sort) => setState(() => _sort = sort),
              itemBuilder: (context) => [
                for (final sort in _TaskSort.values)
                  CheckedPopupMenuItem(
                    value: sort,
                    checked: sort == _sort,
                    child: Text(sort.label),
                  ),
              ],
            ),
          ),
        ),
      ],
    ];
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final topPadding = MediaQuery.paddingOf(context).top;
    final selecting = _selectedTasks.isNotEmpty;
    final selectionBar = Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: _SelectionBar(
        count: _selectedTasks.length,
        onReschedule: _rescheduleSelected,
        onCancel: () => setState(_selected.clear),
      ),
    );
    return RefreshIndicator(
      onRefresh: _tasks.load,
      edgeOffset: widget.showTitle ? topPadding + listBarHeight : 0,
      child: CustomScrollView(
        shrinkWrap: widget.listFooter != null && !board,
        slivers: [
          if (widget.showTitle)
            SliverPersistentHeader(
              pinned: !compact,
              delegate: ListAppBar(
                title: widget.project.displayName,
                subtitle: countText,
                mark: widget.project.isInbox
                    ? Icon(
                        Icons.inbox_outlined,
                        color: theme.colorScheme.onSurfaceVariant,
                      )
                    : Icon(
                        Icons.circle,
                        size: 12,
                        color: widget.project.swatch,
                      ),
                actions: actions,
                topPadding: topPadding,
                inset: inset,
                expandedHeight: compact ? 0 : 24 * scale,
              ),
            ),
          if (capture != null) pad(SliverToBoxAdapter(child: capture)),
          if (selecting)
            pad(SliverToBoxAdapter(child: selectionBar))
          else if (!widget.showTitle)
            pad(
              SliverToBoxAdapter(
                child: _ListHeader(
                  count: countText,
                  toggle: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: actions,
                  ),
                ),
              ),
            ),
          if (status != null)
            SliverFillRemaining(hasScrollBody: false, child: status)
          else if (board)
            SliverFillRemaining(
              child: ProjectBoard(
                tasks: _tasks,
                labels: widget.labels,
                onToggle: _toggle,
                onOpen: _open,
                onMove: (task, sectionId, ids) =>
                    _run(() => _tasks.moveTask(task, sectionId, ids)),
                onAddTask: _addTaskToBoard,
                onAddSection: sectionsAvailable ? _addSection : null,
                onSectionAction: _sectionAction,
              ),
            )
          else ...[
            if (rows.isEmpty && done.isEmpty)
              // The empty list keeps the list's place: the same well,
              // holding one quiet line instead of rows.
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  inset + _listGutter,
                  Space.xs,
                  inset + _listGutter,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: SoftWell(
                    radius: Soft.controlRadius,
                    padding: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Space.xl,
                        vertical: Space.xxl,
                      ),
                      child: Column(
                        children: [
                          Icon(
                            Icons.task_alt_rounded,
                            size: 28,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(height: Space.md),
                          Text(
                            'هنوز کاری در «${widget.project.displayName}» نیست.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: Space.xs),
                          Text(
                            widget.listFooter == null
                                ? 'کار تازه را در کادر افزودن بنویسید.'
                                : 'با دکمهٔ + اولین کار را اضافه کنید.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (rows.isNotEmpty)
              SliverPadding(
                // Rows carry the gutter themselves, inside one well on the
                // soft ground.
                padding: EdgeInsets.symmetric(horizontal: inset + _listGutter),
                sliver: SoftSliverWell(
                  radius: Soft.controlRadius,
                  sliver: SliverPadding(
                    padding: const EdgeInsets.symmetric(vertical: Space.xs),
                    sliver: SliverReorderableList(
                      itemCount: rows.length,
                      onReorderItem: (from, to) => _onReorder(rows, from, to),
                      itemBuilder: (context, index) => switch (rows[index]) {
                        _TaskRow(:final task, :final depth) => RowMotion(
                          key: ValueKey(task.id),
                          entering: _entering.remove(task.id),
                          leaving: _leaving.containsKey(task.id),
                          onExited: () => _leaving[task.id]?.complete(),
                          child: _taskSurface(
                            color: _selected.contains(task.id)
                                ? theme.colorScheme.secondaryContainer
                                : null,
                            child: HoverRegion(
                              child: TaskTile(
                                selected: _selected.contains(task.id),
                                onLongPress: () => _toggleSelected(task),
                                // A row folding away shows as checked meanwhile.
                                task: _leaving.containsKey(task.id)
                                    ? task.copyWith(completedAt: DateTime.now())
                                    : task,
                                stamped: _leaving.containsKey(task.id),
                                dense: true,
                                divider: false,
                                labels: [
                                  for (final id in task.labelIds)
                                    ?widget.labels?.byId(id),
                                ],
                                depth: depth,
                                folded: _tasks.openChildren(task).isEmpty
                                    ? null
                                    : _tasks.isFolded(task),
                                onFold: () => _tasks.setFolded(
                                  task,
                                  !_tasks.isFolded(task),
                                ),
                                onToggle: () => _toggle(task),
                                onOpen: () => _selectedTasks.isNotEmpty
                                    ? _toggleSelected(task)
                                    : _open(task),
                                // Beside the checkbox where a pointer reveals it
                                // on hover; at the row's end on touch screens.
                                leading: touch || _sort != _TaskSort.manual
                                    ? null
                                    : handle(index),
                                trailing: touch && _sort == _TaskSort.manual
                                    ? handle(index)
                                    : null,
                              ),
                            ),
                          ),
                        ),
                        _HeaderRow(:final section) => SectionHeader(
                          key: ValueKey('section-${section.id}'),
                          section: section,
                          taskCount: _tasks.openIn(section.id).length,
                          isFirst: section.id == sections.first.id,
                          isLast: section.id == sections.last.id,
                          onToggle: () => _run(
                            () => _tasks.setCollapsed(
                              section,
                              !section.isCollapsed,
                            ),
                          ),
                          onAddTask: () => _addTaskTo(section),
                          onAction: (action) => _sectionAction(section, action),
                        ),
                      },
                    ),
                  ),
                ),
              ),
            if (sectionsAvailable)
              pad(
                SliverToBoxAdapter(
                  child: Padding(
                    // The button's own 12 puts its icon on the gutter.
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      Space.xs,
                      Space.sm,
                      Space.xs,
                      0,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _addSection,
                        icon: const Icon(Icons.playlist_add),
                        label: const Text('افزودن بخش'),
                      ),
                    ),
                  ),
                ),
              ),
            if (showingCompleted) ...[
              pad(
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      Space.gutter,
                      Space.sectionTop,
                      Space.gutter,
                      Space.sectionBottom,
                    ),
                    child: Text(
                      done.isEmpty ? 'کار انجام‌شده‌ای نیست' : 'انجام‌شده',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              if (visibleDone.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: inset + _listGutter,
                  ),
                  sliver: SoftSliverWell(
                    radius: Soft.controlRadius,
                    sliver: SliverPadding(
                      padding: const EdgeInsets.symmetric(vertical: Space.xs),
                      sliver: SliverList.list(
                        children: [
                          for (final task in visibleDone)
                            _taskSurface(
                              child: TaskTile(
                                key: ValueKey('done-${task.id}'),
                                dense: true,
                                task: task,
                                divider: false,
                                onToggle: () => _toggle(task),
                                onOpen: () => _open(task),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (visibleDone.length < done.length)
                pad(
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(Space.gutter),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: _toolbarSurface(
                          child: TextButton(
                            onPressed: () => setState(
                              () => _completedLimit += _completedBatchSize,
                            ),
                            child: const Text('نمایش کارهای قدیمی‌تر'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ],
          if (widget.listFooter == null)
            SliverToBoxAdapter(
              child: SizedBox(height: widget.showQuickCapture ? 24 : 96),
            ),
        ],
      ),
    );
  }
}

/// The side sheet's width beside the list.

/// Where no app bar names the project: how many tasks are open, and the
/// completed-tasks toggle beside them.
class _ListHeader extends StatelessWidget {
  const _ListHeader({required this.count, required this.toggle});

  final String count;
  final Widget toggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        _listGutter,
        Space.sm,
        _listGutter,
        Space.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              count,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          toggle,
        ],
      ),
    );
  }
}

/// Shown instead of the filter while tasks are picked.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.onReschedule,
    required this.onCancel,
  });

  final int count;
  final VoidCallback onReschedule;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: 'لغو انتخاب',
          onPressed: onCancel,
          icon: const Icon(Icons.close),
        ),
        Expanded(
          child: Text(
            '${persianDigits(count)} کار انتخاب شد',
            style: Theme.of(context).textTheme.titleSmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        FilledButton.tonalIcon(
          onPressed: onReschedule,
          icon: const Icon(Icons.event),
          label: const Text('تغییر تاریخ'),
        ),
      ],
    );
  }
}

/// The capture field's text, with the parts quick add recognises lit as
/// they are typed. Dismissed parts stay plain text.
class _QuickText extends TextEditingController {
  final ignore = <(int, int)>{};

  QuickTask get parsed =>
      parseQuickTask(text, now: DateTime.now(), ignore: ignore);

  void dismiss(QuickToken token) {
    ignore.add((token.start, token.end));
    notifyListeners();
  }

  @override
  set value(TextEditingValue next) {
    // A dismissal holds only while its text does.
    if (next.text != text) {
      ignore.removeWhere((r) => r.$2 > next.text.length);
    }
    super.value = next;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final tokens = parsed.tokens;
    if (tokens.isEmpty || value.composing.isValid && withComposing) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final lit = style?.copyWith(
      color: scheme.onPrimaryContainer,
      backgroundColor: scheme.primaryContainer,
    );
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final t in tokens) {
      if (t.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, t.start)));
      }
      spans.add(TextSpan(text: text.substring(t.start, t.end), style: lit));
      cursor = t.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return TextSpan(style: style, children: spans);
  }
}

/// One field and one button, pinned under the list and above the keyboard.
/// Dates, times, `#project`, `@label`, `p1`–`p4` and `{deadline}` typed in
/// the text are recognised as you go.
class QuickAddBar extends StatefulWidget {
  const QuickAddBar({
    super.key,
    this.hint = 'افزودن کار…',
    this.error,
    this.pending,
    required this.onAdd,
  });

  final String hint;
  final String? error;
  final bool Function()? pending;

  /// Returns whether the task was added, so the field keeps its text on
  /// failure.
  final Future<bool> Function(
    QuickTask parsed,
    String raw,
    TaskPriority priority,
  )
  onAdd;

  @override
  State<QuickAddBar> createState() => _QuickAddState();
}

class _QuickAddState extends State<QuickAddBar> {
  final _text = _QuickText();
  late final FocusNode _focus = FocusNode()
    ..addListener(() => setState(() => _focused = _focus.hasFocus));
  bool _focused = false;
  TaskPriority _priority = TaskPriority.p4;
  int _draftRevision = 0;
  bool _busy = false;
  bool _submittingRecurring = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _text.text.trim();
    if (raw.isEmpty || _busy) return;
    final parsed = _text.parsed;
    final revision = _draftRevision;
    setState(() {
      _busy = true;
      // A recurrence retry must keep the exact captured intent. Plain
      // captures still allow composing the next task during their request.
      _submittingRecurring = parsed.recurrence != null;
    });
    final added = await widget.onAdd(parsed, raw, _priority);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _submittingRecurring = false;
      if (added && revision == _draftRevision) {
        _text.clear();
        _text.ignore.clear();
        _priority = TaskPriority.p4;
      }
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // One panel: the field, its priority and the send button read
    // as a single control, edged in the accent while it has focus.
    return Panel(
      radius: 22,
      borderColor: _focused ? theme.colorScheme.primary : null,
      padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 8, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.error case final error?)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 4),
              child: Semantics(
                liveRegion: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 96),
                  child: SingleChildScrollView(
                    child: Text(
                      error,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              ),
            ),
          // What the text will set, each part dismissable back to text.
          ValueListenableBuilder(
            valueListenable: _text,
            builder: (context, _, _) {
              final tokens = _text.parsed.tokens;
              if (tokens.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 0, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final token in tokens)
                        InputChip(
                          avatar: Icon(_tokenIcon(token.kind), size: 16),
                          label: Text(token.text),
                          visualDensity: VisualDensity.compact,
                          deleteButtonTooltipMessage:
                              'نادیده گرفتن «${token.text}»',
                          onDeleted:
                              (_submittingRecurring ||
                                  (widget.pending?.call() ?? false))
                              ? null
                              : () => _text.dismiss(token),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  enabled:
                      !(_submittingRecurring ||
                          (widget.pending?.call() ?? false)),
                  focusNode: _focus,
                  textInputAction: TextInputAction.send,
                  maxLength: 500,
                  buildCounter:
                      (
                        _, {
                        required currentLength,
                        required isFocused,
                        maxLength,
                      }) => null,
                  decoration: InputDecoration(
                    hintText: widget.hint,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsetsDirectional.fromSTEB(
                      16,
                      12,
                      4,
                      12,
                    ),
                  ),
                  onSubmitted: (_) => _submit(),
                  onChanged: (_) => _draftRevision++,
                ),
              ),
              PopupMenuButton<TaskPriority>(
                enabled:
                    !(_submittingRecurring ||
                        (widget.pending?.call() ?? false)),
                tooltip: 'اولویت: ${_priority.label}',
                initialValue: _priority,
                icon: Icon(
                  _priority == TaskPriority.p4
                      ? Icons.outlined_flag
                      : Icons.flag,
                  color: _priority == TaskPriority.p4
                      ? theme.colorScheme.onSurfaceVariant
                      : _priority.colorIn(context),
                ),
                onSelected: (p) => setState(() {
                  _priority = p;
                  _draftRevision++;
                }),
                itemBuilder: (context) => [
                  for (final p in TaskPriority.values)
                    PopupMenuItem(
                      value: p,
                      child: Row(
                        children: [
                          Icon(Icons.flag, color: p.colorIn(context)),
                          const SizedBox(width: 12),
                          Text(p.label),
                        ],
                      ),
                    ),
                ],
              ),
              // Send is disabled until there is something to add.
              ValueListenableBuilder(
                valueListenable: _text,
                builder: (context, value, _) {
                  final ready = value.text.trim().isNotEmpty;
                  return IconButton.filled(
                    tooltip:
                        (_submittingRecurring ||
                            (widget.pending?.call() ?? false))
                        ? 'ذخیرهٔ تکرار کار ساخته‌شده'
                        : 'افزودن کار',
                    style: const ButtonStyle(
                      minimumSize: WidgetStatePropertyAll(Size(48, 48)),
                    ),
                    onPressed: _busy || !ready ? null : _submit,
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

IconData _tokenIcon(QuickTokenKind kind) => switch (kind) {
  QuickTokenKind.date => Icons.event,
  QuickTokenKind.time => Icons.schedule,
  QuickTokenKind.priority => Icons.flag,
  QuickTokenKind.project => Icons.folder_outlined,
  QuickTokenKind.label => Icons.sell_outlined,
  QuickTokenKind.deadline => Icons.hourglass_bottom,
  QuickTokenKind.section => Icons.view_agenda_outlined,
  QuickTokenKind.recurrence => Icons.repeat,
};

class _FolderNotice extends StatelessWidget {
  const _FolderNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_outlined,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'پوشه فقط پروژه نگه می‌دارد. یکی از پروژه‌های داخلش را باز کنید.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
