import 'package:flutter/material.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/app/spacing.dart';
import 'package:menwaal/app/list_app_bar.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/date_labels.dart';
import 'package:menwaal/core/text/persian_digits.dart';
import 'package:menwaal/features/labels/application/labels_controller.dart';
import 'package:menwaal/features/labels/data/label.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/tasks/application/tasks_controller.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:menwaal/features/tasks/presentation/due_picker.dart';
import 'package:menwaal/features/tasks/presentation/task_detail_sheet.dart';
import 'package:menwaal/features/tasks/presentation/task_messages.dart';
import 'package:menwaal/features/tasks/presentation/task_tile.dart';

/// Open tasks associated with a label across projects.
class LabelTasksView extends StatefulWidget {
  const LabelTasksView({
    super.key,
    required this.api,
    required this.token,
    required this.projects,
    required this.label,
    required this.labels,
    this.sectionsApi,
    this.refreshRevision = 0,
  });

  final TasksApi api;
  final int refreshRevision;
  final String? Function() token;
  final List<Project> Function() projects;
  final Label label;
  final LabelsController labels;
  final SectionsApi? sectionsApi;

  @override
  State<LabelTasksView> createState() => _LabelTasksViewState();
}

class _LabelTasksViewState extends State<LabelTasksView> {
  List<Task> _tasks = const [];
  bool _loading = true;
  bool _openingTask = false;
  TasksController? _editorController;
  Task? _editingTask;
  var _editorKey = GlobalKey<TaskDetailEditorState>();

  @override
  void dispose() {
    ++_loadGeneration;
    _editorController?.dispose();
    super.dispose();
  }

  Future<void> _editorResult(TaskSheetResult? result) async {
    final controller = _editorController;
    final task = _editingTask;
    setState(() {
      _editingTask = null;
      _editorController = null;
    });
    if (result == TaskSheetResult.deleted &&
        controller != null &&
        task != null) {
      await _run((_) => controller.delete(task));
    }
    controller?.dispose();
    if (mounted) await _load();
  }

  Widget _withEditor(Widget list) {
    final task = _editingTask;
    final controller = _editorController;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: list),
        if (task != null && controller != null)
          SizedBox(
            width: 360,
            child: TaskDetailEditor(
              key: _editorKey,
              controller: controller,
              task: task,
              projects: widget.projects(),
              labels: widget.labels,
              onResult: _editorResult,
            ),
          ),
      ],
    );
  }

  Object? _error;
  int _loadGeneration = 0;
  String? _activeToken;

  DateTime get _today => dayOf(DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LabelTasksView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshRevision != oldWidget.refreshRevision &&
        widget.token() == _activeToken) {
      _load();
    }
    if (widget.token() != _activeToken) {
      _editorController?.dispose();
      _editorController = null;
      _editingTask = null;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = widget.token();
    if (token == null) {
      _activeToken = null;
      if (mounted) {
        setState(() {
          _tasks = const [];
          _loading = false;
          _error = const ApiException('برای دیدن کارها دوباره وارد شوید.');
        });
      }
      return;
    }
    final accountChanged = _activeToken != token;
    _activeToken = token;
    setState(() {
      _loading = true;
      _error = null;
      if (accountChanged) {
        _tasks = const [];
      }
    });
    try {
      final tasks = await widget.labels.api.listLabelTasks(
        token,
        widget.label.id,
      );
      widget.labels.load();
      if (!mounted ||
          generation != _loadGeneration ||
          widget.token() != token) {
        return;
      }
      setState(() {
        _tasks = tasks;
        _loading = false;
      });
    } catch (error) {
      if (!mounted ||
          generation != _loadGeneration ||
          widget.token() != token) {
        return;
      }
      setState(() {
        _error = error;
        _loading = false;
      });
    }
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

  Future<void> _run(Future<void> Function(String token) action) async {
    final token = widget.token();
    if (token == null) return;
    try {
      await action(token);
    } catch (error) {
      if (mounted) showTaskError(context, error);
    }
  }

  Future<void> _complete(Task task) => _run((token) async {
    await widget.api.closeTask(token, task.id);
    if (!mounted) return;
    setState(() => _tasks = [..._tasks]..removeWhere((t) => t.id == task.id));
  });

  /// Moves [task] to [day], keeping its time of day when it has one;
  /// undo puts it back.
  Future<void> _moveTo(Task task, DateTime day) => _run((token) async {
    final due = task.due;
    if (due == null || daysBetween(due.day, day) == 0) return;
    final time = due.localTime;
    final next = due.isTimed && due.timezone != null
        ? TaskDue.at(
            DateTime(day.year, day.month, day.day, time!.hour, time.minute),
            due.timezone!,
          )
        : TaskDue.onDay(day);
    await widget.api.rescheduleTasks(token, [task.id], next);
    await _load();
    if (!mounted) return;
    final settings = CalendarScope.of(context);
    _snack(
      '«${task.title}» به ${relativeDay(day, settings, today: _today)} رفت.',
      undo: () => _run((token) async {
        await widget.api.rescheduleTasks(token, [task.id], due);
        await _load();
      }),
    );
  });

  /// The non-drag way to move a task: pick its day.
  Future<void> _pickDay(Task task) async {
    final picked = await showDuePicker(
      context,
      dueOnly: true,
      initial: task.dates,
      now: _today,
    );
    final day = picked?.due?.day;
    if (day != null && mounted) await _moveTo(task, day);
  }

  /// Opens [task] in the editor over this view, with its project's tasks
  /// loaded behind it for sections and subtasks.
  Future<void> _openTask(Task task) async {
    if (_openingTask || _editingTask?.id == task.id) return;
    if (!await (_editorKey.currentState?.canLeave() ?? Future.value(true)) ||
        !mounted) {
      return;
    }
    final requestToken = widget.token();
    if (requestToken == null) return;
    _openingTask = true;
    var retained = false;
    final controller = TasksController(
      api: widget.api,
      sectionsApi: widget.sectionsApi,
      token: widget.token,
      projectId: task.projectId,
    );
    try {
      // An editor needs the complete project context, including completed
      // children. A failed load must never open a partial, stale editor.
      await controller.setShowCompleted(true);
      if (!mounted || widget.token() != requestToken) return;
      final current = controller.taskById(task.id);
      if (controller.error != null || current == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('جزئیات کار دریافت نشد؛ دوباره تلاش کنید.'),
            action: SnackBarAction(
              label: 'تلاش دوباره',
              onPressed: () => _openTask(task),
            ),
          ),
        );
        return;
      }
      if ((context.size?.width ?? 0) >= 760) {
        final previous = _editorController;
        setState(() {
          _editorController = controller;
          _editingTask = current;
          _editorKey = GlobalKey<TaskDetailEditorState>();
        });
        retained = true;
        previous?.dispose();
        return;
      }
      final result = await showTaskDetailSheet(
        context,
        controller: controller,
        task: current,
        projects: widget.projects(),
        labels: widget.labels,
      );
      if (result == TaskSheetResult.deleted) {
        await _run((_) => controller.delete(current));
      }
    } finally {
      if (!retained) controller.dispose();
      _openingTask = false;
    }
    if (mounted && widget.token() == requestToken) await _load();
  }

  Project? _projectOf(Task task) {
    for (final p in widget.projects()) {
      if (p.id == task.projectId) return p;
    }
    return null;
  }

  Widget _row(Task task, {required bool last}) {
    final project = _projectOf(task);
    return TaskTile(
      key: ValueKey(task.id),
      task: task,
      divider: !last,
      dense: true,
      showToday: true,
      showDue: true,
      tag: project == null ? null : _ProjectTag(project: project),
      labels: [for (final id in task.labelIds) ?widget.labels.byId(id)],
      onToggle: () => _complete(task),
      onOpen: () => _openTask(task),
      trailing: task.due == null
          ? null
          : IconButton(
              tooltip: 'تغییر روز «${task.title}»',
              onPressed: () => _pickDay(task),
              icon: const Icon(Icons.event_outlined),
            ),
    );
  }

  /// One panel holding a day's tasks.
  Widget _card(List<Task> tasks) {
    // Rows run edge to edge and carry the gutter themselves.
    final list = Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          for (var i = 0; i < tasks.length; i++)
            _row(tasks[i], last: i == tasks.length - 1),
        ],
      ),
    );
    // On the soft ground a day's tasks sit in one well.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.gutter - 2),
      child: SoftWell(child: list),
    );
  }

  @override
  Widget build(BuildContext context) => _withEditor(
    LayoutBuilder(
      builder: (context, constraints) {
        final inset = ((constraints.maxWidth - 760) / 2).clamp(
          0.0,
          double.infinity,
        );
        final topPadding = MediaQuery.paddingOf(context).top;
        final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
        final count = _tasks.isEmpty
            ? 'کار بازی با این برچسب نیست'
            : '${persianDigits(_tasks.length)} کار';
        return RefreshIndicator(
          onRefresh: _load,
          edgeOffset: topPadding + listBarHeight,
          child: CustomScrollView(
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: ListAppBar(
                  background: Soft.ground(context),
                  title: widget.label.tag,
                  subtitle: count,
                  mark: Icon(Icons.sell, color: widget.label.swatch),
                  actions: [
                    IconButton(
                      tooltip: 'به‌روزرسانی',
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                  topPadding: topPadding,
                  inset: inset,
                  expandedHeight: constraints.maxHeight < 240 ? 0 : 24 * scale,
                ),
              ),
              if (_loading && _tasks.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null && _tasks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(taskErrorMessage(_error!)),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('تلاش دوباره'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, Space.sm, inset, 32),
                  sliver: SliverToBoxAdapter(
                    child: _tasks.isEmpty
                        ? const _Quiet('هنوز کاری این برچسب را ندارد.')
                        : _card(_tasks),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        Space.gutter,
        Space.sm,
        Space.gutter,
        Space.sm,
      ),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// The project a gathered task belongs to.
class _ProjectTag extends StatelessWidget {
  const _ProjectTag({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        project.isInbox
            ? Icon(Icons.inbox_outlined, size: 14, color: color)
            : Icon(Icons.circle, size: 8, color: project.swatch),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            project.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// The coming week as a row of days; a dot marks days with tasks, and a
/// tap scrolls the agenda to that day.
