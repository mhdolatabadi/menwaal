import 'dart:math' as math;

import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/date_labels.dart';
import 'package:menwaal/core/text/persian_digits.dart';
import 'package:menwaal/features/calendar/week_event_layout.dart';
import 'package:menwaal/features/calendar/calendar_event.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:menwaal/core/widgets/safe_bottom_sheet.dart';
import 'package:menwaal/app/press_depth.dart';
import 'package:menwaal/app/soft.dart';

/// Scrollable, accessible seven-day timetable with real-time positions.
/// This is a view of Menval tasks, not a Google Calendar data import.
class WeekTimeGrid extends StatefulWidget {
  const WeekTimeGrid({
    super.key,
    required this.start,
    required this.tasks,
    required this.selected,
    required this.now,
    required this.onSelectDay,
    required this.onOpenTask,
    this.events = const [],
    this.onOpenEvent,
    this.onSelectTimeRange,
  });

  final DateTime start;
  final List<Task> tasks;
  final DateTime selected;
  final DateTime now;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<Task> onOpenTask;
  final List<CalendarEvent> events;
  final ValueChanged<CalendarEvent>? onOpenEvent;
  final void Function(DateTime day, int start, int end)? onSelectTimeRange;

  @override
  State<WeekTimeGrid> createState() => _WeekTimeGridState();
}

class _WeekTimeGridState extends State<WeekTimeGrid> {
  static const _gutter = 44.0;
  static const _hourHeight = 48.0;
  late final ScrollController _vertical = ScrollController(
    initialScrollOffset: 8 * _hourHeight,
  );
  final ScrollController _horizontal = ScrollController();
  bool _scrollToSelectedDay = true;

  @override
  void didUpdateWidget(covariant WeekTimeGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.start != widget.start ||
        oldWidget.selected != widget.selected) {
      _scrollToSelectedDay = true;
    }
  }

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scheme = Theme.of(context).colorScheme;
      // Keep all seven weekday lanes visible on mobile without horizontal scroll.
      final rtl = Directionality.of(context) == TextDirection.rtl;
      final width = constraints.maxWidth;
      final dayWidth = (width - _gutter) / 7;
      if (_scrollToSelectedDay) {
        _scrollToSelectedDay = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_horizontal.hasClients) return;
          final day = daysBetween(widget.start, widget.selected).clamp(0, 6);
          final target = math.max(0, day - 1) * dayWidth;
          _horizontal.jumpTo(
            target.clamp(0.0, _horizontal.position.maxScrollExtent).toDouble(),
          );
        });
      }
      final days = [
        for (var i = 0; i < 7; i++)
          DateTime(widget.start.year, widget.start.month, widget.start.day + i),
      ];
      final allDay = [
        for (var day = 0; day < 7; day++)
          widget.tasks.where((task) {
            return task.due?.isTimed == false &&
                weekDayIndex(task, widget.start) == day;
          }).toList(),
      ];
      final blocks = layoutWeekEvents(
        widget.tasks,
        widget.start,
        events: widget.events,
      );
      final hasAllDay = allDay.any((tasks) => tasks.isNotEmpty);
      final allDayHeight = hasAllDay
          ? math.max(54.0, MediaQuery.textScalerOf(context).scale(30) + 10)
          : 36.0;
      final todayIndex = daysBetween(widget.start, widget.now);
      final timeY =
          (widget.now.hour * 60 + widget.now.minute) / 60 * _hourHeight;

      return SingleChildScrollView(
        controller: _horizontal,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          height: constraints.maxHeight,
          child: Column(
            children: [
              SizedBox(
                height: 64,
                child: Row(
                  children: [
                    if (!rtl) const SizedBox(width: _gutter),
                    for (final day in days)
                      SizedBox(
                        width: dayWidth,
                        child: _dayHeader(day, dayWidth),
                      ),
                    if (rtl) const SizedBox(width: _gutter),
                  ],
                ),
              ),
              SizedBox(
                height: allDayHeight,
                child: Row(
                  children: [
                    if (!rtl)
                      SizedBox(
                        width: _gutter,
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'تمام‌روز',
                              maxLines: 1,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ),
                      ),
                    for (var day = 0; day < 7; day++)
                      SizedBox(
                        width: dayWidth,
                        child: _allDayCell(days[day], allDay[day]),
                      ),
                    if (rtl)
                      SizedBox(
                        width: _gutter,
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'تمام‌روز',
                              maxLines: 1,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: _vertical,
                  child: SizedBox(
                    height: 24 * _hourHeight + 80,
                    child: Stack(
                      clipBehavior: Clip.hardEdge,
                      children: [
                        for (var day = 0; day < 7; day++)
                          Positioned(
                            top: 0,
                            bottom: 80,
                            right: rtl ? day * dayWidth + 3 : null,
                            left: rtl ? null : _gutter + day * dayWidth + 3,
                            width: dayWidth - 6,
                            child: _TimeSelectionLane(
                              key: ValueKey(
                                'week-time-lane-${dateKey(days[day])}',
                              ),
                              hourHeight: _hourHeight,
                              onSelected: widget.onSelectTimeRange == null
                                  ? null
                                  : (start, end) => widget.onSelectTimeRange!(
                                      days[day],
                                      start,
                                      end,
                                    ),
                            ),
                          ),
                        // One shared hour gutter keeps each lane aligned.
                        for (var hour = 0; hour < 24; hour++)
                          Positioned(
                            top: hour * _hourHeight + 4,
                            left: 2,
                            width: _gutter - 8,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                persianDigits(
                                  '${hour.toString().padLeft(2, '0')}:00',
                                ),
                                maxLines: 1,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          ),
                        for (final placement in blocks)
                          _event(placement, dayWidth, scheme),
                        if (todayIndex >= 0 && todayIndex < 7)
                          Positioned(
                            top: timeY,
                            right: rtl ? todayIndex * dayWidth : null,
                            left: rtl ? null : _gutter + todayIndex * dayWidth,
                            width: dayWidth,
                            child: IgnorePointer(
                              child: Center(
                                child: Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: scheme.onSurfaceVariant,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: scheme.shadow.withValues(
                                          alpha: 0.12,
                                        ),
                                        blurRadius: 4,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _allDayCell(DateTime day, List<Task> tasks) {
    if (tasks.isEmpty) return const SizedBox.shrink();
    final first = tasks.first;
    final multiple = tasks.length > 1;
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        color: Soft.surface(context),
        shape: RoundedRectangleBorder(
          side: Soft.hairline(context),
          borderRadius: BorderRadius.circular(8),
        ),
        child: InkWell(
          key: ValueKey(
            multiple
                ? 'week-all-day-more-${dateKey(day)}'
                : 'week-all-day-${first.id}',
          ),
          borderRadius: BorderRadius.circular(8),
          onTap: multiple
              ? () => _openAllDay(day, tasks)
              : () => widget.onOpenTask(first),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  first.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style?.copyWith(color: scheme.onSurface),
                ),
                if (multiple)
                  Text(
                    '+${persianDigits('${tasks.length - 1}')}',
                    textDirection: TextDirection.ltr,
                    semanticsLabel:
                        '${persianDigits('${tasks.length}')} کار تمام‌روز',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openAllDay(DateTime day, List<Task> tasks) {
    widget.onSelectDay(day);
    showSafeBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(
              formatDate(day, CalendarScope.of(context), withWeekday: true),
            ),
          ),
          for (final task in tasks)
            ListTile(
              title: Text(task.title),
              onTap: () {
                Navigator.pop(sheetContext);
                widget.onOpenTask(task);
              },
            ),
        ],
      ),
    );
  }

  Widget _dayHeader(DateTime day, double width) {
    final settings = CalendarScope.of(context);
    final theme = Theme.of(context);
    final selected = daysBetween(widget.selected, day) == 0;
    final content = SizedBox(
      width: math.max(0.0, width - 6),
      height: 56,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                width < 70
                    ? weekdayInitials[day.weekday - 1]
                    : weekdayNames[day.weekday - 1],
                style: theme.textTheme.labelSmall,
              ),
              Text(
                persianDigits(
                  settings.isJalali
                      ? formatDate(day, settings).split(' ').first
                      : '${day.day}',
                ),
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
        ),
      ),
    );
    return Center(
      child: Semantics(
        label: formatDate(day, settings, withWeekday: true),
        selected: selected,
        button: true,
        child: PressDepth(
          child: InkWell(
            key: ValueKey('week-day-${dateKey(day)}'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => widget.onSelectDay(day),
            child: selected
                ? SoftWell(radius: 12, padding: EdgeInsets.zero, child: content)
                : content,
          ),
        ),
      ),
    );
  }

  Widget _event(WeekEventPlacement block, double dayWidth, ColorScheme scheme) {
    const gap = 3.0;
    final laneWidth = (dayWidth - gap * 2) / block.columns;
    final top = block.startMinute / 60 * _hourHeight;
    final height = math.min(
      24 * _hourHeight - top,
      math.max(
        24.0,
        (block.endMinute - block.startMinute) / 60 * _hourHeight - 2,
      ),
    );
    // Each overnight segment belongs to its own calendar day. The original
    // task due time is still available in the task details sheet.
    String clock(int minute) => persianDigits(
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}',
    );
    final startTime = clock(block.startMinute);
    final displayTime =
        block.event == null && block.task?.durationMinutes == null
        ? startTime
        : '$startTime–${clock(block.endMinute)}';
    final external = block.event?.readOnly == true;
    final color = block.task?.isCompleted == true
        ? scheme.surfaceContainerHighest
        : block.task?.priority == TaskPriority.p1
        ? scheme.errorContainer
        : external
        ? scheme.secondaryContainer
        : scheme.primaryContainer;
    final textColor = block.task?.priority == TaskPriority.p1
        ? scheme.onErrorContainer
        : external
        ? scheme.onSecondaryContainer
        : scheme.onPrimaryContainer;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final offset = block.dayIndex * dayWidth + block.column * laneWidth + gap;
    return Positioned(
      top: top,
      right: rtl ? offset : null,
      left: rtl ? null : _gutter + offset,
      width: laneWidth - gap,
      height: height,
      child: Semantics(
        label:
            '${external
                ? 'رویداد تقویم متصل '
                : block.event != null
                ? 'رویداد '
                : ''}${block.title}، $displayTime',
        button: true,
        child: PressDepth(
          child: Material(
            color: color,
            elevation: 1.3,
            shadowColor: scheme.shadow.withValues(alpha: 0.19),
            borderRadius: BorderRadius.circular(9),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey(
                'week-${block.event == null ? 'timed' : 'event'}-${block.id}-${block.dayIndex}',
              ),
              onTap: () => block.event != null
                  ? widget.onOpenEvent?.call(block.event!)
                  : widget.onOpenTask(block.task!),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        block.title,
                        maxLines: height > 55 ? 3 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          height: 1.1,
                        ),
                      ),
                    ),
                    if (height > MediaQuery.textScalerOf(context).scale(42))
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          laneWidth < 100
                              ? clock(block.startMinute)
                              : displayTime,
                          maxLines: 1,
                          style: TextStyle(color: textColor, fontSize: 10),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TimeSelectionLane extends StatefulWidget {
  const _TimeSelectionLane({
    super.key,
    required this.hourHeight,
    this.onSelected,
  });

  final double hourHeight;
  final void Function(int start, int end)? onSelected;

  @override
  State<_TimeSelectionLane> createState() => _TimeSelectionLaneState();
}

class _TimeSelectionLaneState extends State<_TimeSelectionLane> {
  int? _anchor;
  int? _cursor;

  int _minute(Offset point) =>
      ((point.dy / widget.hourHeight * 4).round() * 15).clamp(0, 1440);

  void _begin(Offset point) => setState(() {
    _anchor = math.min(_minute(point), 1425);
    _cursor = _anchor;
  });

  void _update(Offset point) => setState(() => _cursor = _minute(point));

  (int, int)? get _range {
    final anchor = _anchor, cursor = _cursor;
    if (anchor == null || cursor == null) return null;
    final start = math.min(anchor, cursor);
    return (start, math.max(start + 15, math.max(anchor, cursor)));
  }

  void _clear() => setState(() => _anchor = _cursor = null);

  void _commit() {
    final range = _range;
    _clear();
    if (range != null) widget.onSelected?.call(range.$1, range.$2);
  }

  @override
  Widget build(BuildContext context) {
    final range = _range;
    final scheme = Theme.of(context).colorScheme;
    String clock(int minute) => persianDigits(
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}',
    );
    final lane = Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: BorderDirectional(end: Soft.hairline(context)),
          ),
        ),
        if (range != null)
          Positioned(
            top: range.$1 / 60 * widget.hourHeight,
            height: (range.$2 - range.$1) / 60 * widget.hourHeight,
            left: 0,
            right: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                border: Border.all(color: scheme.primary),
                borderRadius: BorderRadius.circular(8),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${clock(range.$1)}–${clock(range.$2)}',
                  textDirection: TextDirection.ltr,
                  style: TextStyle(color: scheme.onPrimaryContainer),
                ),
              ),
            ),
          ),
      ],
    );
    if (widget.onSelected == null) return lane;
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        supportedDevices: const {PointerDeviceKind.mouse},
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (details) => _begin(details.localPosition),
        onVerticalDragUpdate: (details) => _update(details.localPosition),
        onVerticalDragEnd: (_) => _commit(),
        onVerticalDragCancel: _clear,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          supportedDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
          },
          onLongPressStart: (details) => _begin(details.localPosition),
          onLongPressMoveUpdate: (details) => _update(details.localPosition),
          onLongPressEnd: (_) => _commit(),
          onLongPressCancel: _clear,
          child: lane,
        ),
      ),
    );
  }
}
