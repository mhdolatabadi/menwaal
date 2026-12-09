import 'package:menval/features/time_tracking/time_tracking.dart';
import 'package:menval/features/time_tracking/time_tracking_view.dart';
import 'package:flutter/material.dart';
import 'package:menval/app/motion.dart';
import 'package:menval/app/design_tokens.dart';
import 'package:menval/app/press_depth.dart';
import 'package:menval/app/spacing.dart';
import 'package:menval/core/calendar/calendar_scope.dart';
import 'package:menval/core/calendar/date_labels.dart';
import 'package:menval/core/text/persian_digits.dart';
import 'package:menval/features/labels/data/label.dart';
import 'package:menval/features/labels/presentation/label_widgets.dart';
import 'package:menval/features/tasks/data/checklist.dart';
import 'package:menval/features/tasks/data/task.dart';
import 'package:menval/features/tasks/presentation/priority_color.dart';

/// Indent per subtask level. Five levels stay usable at 320 px.
const subtaskIndent = 20.0;

/// One task row: a round checkbox in the priority color, the title, the
/// first line of the description, and subtask and checklist progress.
class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.onToggle,
    required this.onOpen,
    this.trailing,
    this.leading,
    this.depth = 0,
    this.folded,
    this.onFold,
    this.onLongPress,
    this.selected = false,
    this.stamped = false,
    this.divider = true,
    this.tag,
    this.labels = const [],
    this.showToday = true,
    this.showDue = true,
    this.dense = false,
  });

  final Task task;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final Widget? trailing;

  /// Shown before the checkbox, such as a drag handle on wide screens.
  final Widget? leading;

  /// 0 for a top-level task, 1 for its subtasks, and so on.
  final int depth;

  /// Whether the open subtasks are hidden; null when there are none to show.
  final bool? folded;
  final VoidCallback? onFold;

  /// Starts selecting several tasks.
  final VoidCallback? onLongPress;

  /// Picked for a bulk change.
  final bool selected;

  /// Just checked off and about to fold away: stamped «انجام شد», so
  /// nothing leaves the list without saying so.
  final bool stamped;

  /// The hairline under the row; off for the last row of a group.
  final bool divider;

  /// Where the task lives, in views that gather tasks from many projects.
  final Widget? tag;

  /// The task's labels, shown as @tags.
  final List<Label> labels;

  /// Off under a «امروز» heading, where saying «today» again is noise; a
  /// time or duration still shows.
  final bool showToday;

  /// On a clock lane the due time belongs to its rail, not repeated in a pill.
  final bool showDue;

  /// Tighter rows for the soft «امروز» well; the check keeps its 48 target.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = task.isCompleted;
    final firstLine = descriptionPreview(task.description);
    final checklist = parseChecklist(task.description);
    final dated = (showDue && task.due != null) || task.deadline != null;
    if (dense &&
        !task.hasSubtasks &&
        checklist.isEmpty &&
        task.deadline == null &&
        task.dates.durationMinutes == null &&
        tag == null &&
        labels.isEmpty &&
        !stamped) {
      return Semantics(
        selected: selected,
        child: Material(
          color: selected
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surface,
          elevation: 3,
          shadowColor: theme.colorScheme.shadow.withValues(alpha: 0.18),
          borderRadius: MenvalDesignTokens.radius,
          clipBehavior: Clip.antiAlias,
          child: PressDepth(
            child: InkWell(
              onTap: onOpen,
              onLongPress: onLongPress,
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  Space.xs + subtaskIndent * depth,
                  2,
                  Space.xs,
                  2,
                ),
                child: Row(
                  children: [
                    ?leading,
                    _PriorityCheck(task: task, onToggle: onToggle),
                    const SizedBox(width: 4),
                    Expanded(
                      // Today uses SliverFillRemaining(hasScrollBody: false),
                      // which queries intrinsic heights. Keep this subtree free
                      // of LayoutBuilder so the row can answer that query.
                      child: Builder(
                        builder: (context) {
                          final title = Text(
                            task.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                              decoration: done
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: done
                                  ? theme.colorScheme.onSurfaceVariant
                                  : theme.colorScheme.onSurface,
                            ),
                          );
                          if (!dated) return title;
                          final dates = TaskDateLabels(
                            task: task,
                            showToday: showToday,
                            showDue: showDue,
                          );
                          if (MediaQuery.sizeOf(context).width < 600 ||
                              MediaQuery.textScalerOf(context).scale(1) > 1.3) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: Space.xs,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  title,
                                  const SizedBox(height: Space.xs),
                                  dates,
                                ],
                              ),
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: title),
                              const SizedBox(width: Space.sm),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 120,
                                ),
                                child: dates,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    ?trailing,
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final row = InkWell(
      onTap: onOpen,
      onLongPress: onLongPress,
      child: Padding(
        // The 48 check target starts 4 in, so its 22 circle sits near the
        // gutter and the title starts on the content keyline.
        padding: EdgeInsetsDirectional.fromSTEB(
          Space.xs + subtaskIndent * depth,
          Space.xs,
          Space.xs,
          Space.xs,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ?leading,
            _PriorityCheck(task: task, onToggle: onToggle),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: dense ? 4 : 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (dense
                                  ? theme.textTheme.bodyMedium
                                  : theme.textTheme.bodyLarge)
                              ?.copyWith(
                                decoration: done
                                    ? TextDecoration.lineThrough
                                    : null,
                                color: done
                                    ? theme.colorScheme.onSurfaceVariant
                                    : theme.colorScheme.onSurface,
                              ),
                    ),
                    if (!dense && firstLine.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        firstLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (stamped) ...[
                      const SizedBox(height: 4),
                      const _DoneStamp(),
                    ] else if (task.hasSubtasks ||
                        checklist.isNotEmpty ||
                        dated ||
                        tag != null ||
                        labels.isNotEmpty) ...[
                      const SizedBox(height: Space.xs),
                      Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (task.hasSubtasks)
                            _SubtaskProgress(
                              task: task,
                              folded: folded,
                              onFold: onFold,
                            ),
                          if (checklist.isNotEmpty)
                            _Count(
                              icon: Icons.checklist,
                              label: 'چک‌لیست',
                              done: checklist.where((i) => i.done).length,
                              total: checklist.length,
                            ),
                          if (dated)
                            TaskDateLabels(
                              task: task,
                              showToday: showToday,
                              showDue: showDue,
                            ),
                          ?tag,
                          for (final label in labels) LabelTag(label: label),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (!dense && !done && TrackerScope.of(context) != null)
              ListenableBuilder(
                listenable: TrackerScope.of(context)!,
                builder: (context, _) {
                  final tracker = TrackerScope.of(context)!;
                  final active = tracker.active;
                  final running = active?.taskId == task.id;
                  return IconButton(
                    tooltip: running ? 'توقف ثبت زمان' : 'ثبت زمان این کار',
                    onPressed: tracker.busy
                        ? null
                        : () => running
                              ? tracker.stop(active!)
                              : startTracking(context, tracker, task),
                    icon: Icon(
                      running
                          ? Icons.stop_circle_outlined
                          : Icons.play_circle_outline,
                      size: 22,
                    ),
                  );
                },
              ),
            ?trailing,
          ],
        ),
      ),
    );
    // Flat rows on the page: no boxes, a hairline from the title's edge.
    return Semantics(
      selected: selected,
      child: Material(
        color: selected
            ? theme.colorScheme.primaryContainer
            : dense
            ? theme.colorScheme.surface
            : Colors.transparent,
        elevation: dense ? 3 : 0,
        shadowColor: theme.colorScheme.shadow.withValues(alpha: 0.18),
        borderRadius: dense ? MenvalDesignTokens.radius : null,
        clipBehavior: dense ? Clip.antiAlias : Clip.none,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PressDepth(child: row),
            if (divider && !dense)
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: Space.keyline + subtaskIndent * depth,
                  end: Space.gutter,
                ),
                child: const Divider(height: 1),
              ),
          ],
        ),
      ),
    );
  }
}

/// "۲/۵" subtasks done; a button that folds the subtasks when there are open
/// ones to show.
class _SubtaskProgress extends StatelessWidget {
  const _SubtaskProgress({required this.task, this.folded, this.onFold});

  final Task task;
  final bool? folded;
  final VoidCallback? onFold;

  @override
  Widget build(BuildContext context) {
    final count = _Count(
      icon: folded == null ? Icons.subdirectory_arrow_left : Icons.expand_less,
      // The chevron turns as the subtasks fold.
      iconTurns: folded == true ? 0.5 : 0,
      label: 'زیرکار',
      done: task.completedSubtaskCount,
      total: task.subtaskCount,
    );
    if (folded == null || onFold == null) return count;
    return Tooltip(
      message: folded! ? 'نمایش زیرکارها' : 'پنهان کردن زیرکارها',
      child: InkWell(
        onTap: onFold,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Align(
            widthFactor: 1,
            alignment: AlignmentDirectional.centerStart,
            child: count,
          ),
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({
    this.iconTurns = 0,
    required this.icon,
    required this.label,
    required this.done,
    required this.total,
  });

  final IconData icon;
  final double iconTurns;
  final String label;
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final text = '${persianDigits(done)}/${persianDigits(total)}';
    return Semantics(
      label: '$label: ${persianDigits(done)} از ${persianDigits(total)}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedRotation(
            turns: iconTurns,
            duration: Motion.of(context, Motion.quick),
            curve: Motion.enter,
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 4),
          Text(
            text,
            textDirection: TextDirection.ltr,
            style: theme.textTheme.labelMedium?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

/// «انجام شد» in the accent, so nothing leaves the list without saying so.
class _DoneStamp extends StatelessWidget {
  const _DoneStamp();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1.25, end: 1),
        duration: Motion.of(context, Motion.quick),
        curve: Curves.easeOutBack,
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.primary, width: 1.2),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            'انجام شد',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

/// The due day (with time and duration) and the deadline; red once they
/// have passed on an open task.
class TaskDateLabels extends StatelessWidget {
  const TaskDateLabels({
    super.key,
    required this.task,
    this.now,
    this.showToday = true,
    this.showDue = true,
  });

  final Task task;
  final DateTime? now;
  final bool showToday;
  final bool showDue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = CalendarScope.of(context);
    final current = now ?? DateTime.now();
    final due = task.due;
    final deadline = task.deadline == null
        ? null
        : parseDateKey(task.deadline!);

    Widget label(
      IconData icon,
      String text,
      String name,
      bool late, {
      Color? tone,
    }) {
      final overdue = late && !task.isCompleted;
      final color = overdue
          ? theme.colorScheme.error
          : task.isCompleted
          ? theme.colorScheme.onSurfaceVariant
          : tone ?? theme.colorScheme.onSurfaceVariant;
      final content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(color: color),
            ),
          ),
        ],
      );
      // Today, tomorrow and late dates sit in a tinted pill of their own
      // color; the rest stay plain so the near ones stand out.
      final tinted = !task.isCompleted && (overdue || tone != null);
      return Semantics(
        label: '${overdue ? 'دیرشده، ' : ''}$name: $text',
        excludeSemantics: true,
        child: tinted
            ? DecoratedBox(
                decoration: BoxDecoration(
                  // Night metadata keeps its contrast even when a room
                  // light is directly behind it. Day pills stay translucent.
                  color: theme.brightness == Brightness.dark
                      ? Color.alphaBlend(
                          color.withValues(alpha: 0.14),
                          theme.colorScheme.surface,
                        )
                      : color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  child: content,
                ),
              )
            : content,
      );
    }

    final quietToday =
        !showToday && due != null && daysBetween(current, due.day) == 0;
    return Wrap(
      spacing: 12,
      children: [
        if (due != null &&
            showDue &&
            !(quietToday && !due.isTimed && task.durationMinutes == null))
          label(
            due.isTimed ? Icons.schedule : Icons.event,
            [
              if (!quietToday) relativeDay(due.day, settings, today: current),
              if (due.isTimed) formatTime(due.localTime!),
              if (task.durationMinutes != null)
                '${quietToday && !due.isTimed ? '' : '· '}${formatDuration(task.durationMinutes!)}',
            ].join(' '),
            'موعد',
            due.isOverdue(current),
            // Today in the brand color, tomorrow in the accent; later dates
            // stay quiet so the near ones stand out.
            tone: switch (daysBetween(current, due.day)) {
              // Light pills take the deeper container ink so the small text
              // clears 4.5:1 on its own tint.
              0 =>
                theme.brightness == Brightness.dark
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onPrimaryContainer,
              1 => theme.colorScheme.tertiary,
              _ => null,
            },
          ),
        if (deadline != null)
          label(
            Icons.hourglass_bottom,
            'مهلت ${formatDate(deadline, settings, today: current)}',
            'مهلت',
            deadline.isBefore(dayOf(current)),
          ),
      ],
    );
  }
}

class _PriorityCheck extends StatelessWidget {
  const _PriorityCheck({required this.task, required this.onToggle});

  final Task task;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = task.priority.colorIn(context);
    final done = task.isCompleted;
    final priority = task.priority == TaskPriority.p4
        ? ''
        : '، ${task.priority.label}';
    return Semantics(
      checked: done,
      label: done
          ? 'برگرداندن «${task.title}»$priority'
          : 'انجام «${task.title}»$priority',
      child: InkResponse(
        onTap: onToggle,
        radius: 24,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              width: MenvalDesignTokens.checkboxSize,
              height: MenvalDesignTokens.checkboxSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done
                    ? color
                    : color.withValues(
                        alpha: task.priority == TaskPriority.p4 ? 0 : 0.12,
                      ),
                border: Border.all(color: color, width: 2),
              ),
              // The check pops in rather than appearing.
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.quick),
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutBack,
                  ),
                  child: child,
                ),
                child: done
                    ? Icon(
                        Icons.check,
                        key: const ValueKey('checked'),
                        size: 14,
                        // Dark fills take the light ink, light fills the dark.
                        color:
                            ThemeData.estimateBrightnessForColor(color) ==
                                Brightness.dark
                            ? (theme.brightness == Brightness.dark
                                  ? theme.colorScheme.onSurface
                                  : theme.colorScheme.surface)
                            : (theme.brightness == Brightness.dark
                                  ? theme.colorScheme.surface
                                  : theme.colorScheme.onSurface),
                      )
                    : const SizedBox.shrink(key: ValueKey('open')),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
