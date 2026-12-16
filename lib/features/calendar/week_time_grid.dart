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
import 'package:menwaal/app/controls.dart';
import 'package:menwaal/app/press_depth.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/app/spacing.dart';

/// Weekly timetable on wide screens and a selected-day agenda on narrow ones.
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
  static const _controlRadius = Soft.controlRadius;
  bool _showHours = false;

  @override
  void dispose() {
    _vertical.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scheme = Theme.of(context).colorScheme;

      final rtl = Directionality.of(context) == TextDirection.rtl;
      final width = constraints.maxWidth;
      final compact = width < 600;
      final selectedIndex = daysBetween(
        widget.start,
        widget.selected,
      ).clamp(0, 6);
      final visibleDays = compact
          ? [selectedIndex]
          : List.generate(7, (i) => i);
      final dayWidth = (width - _gutter) / visibleDays.length;
      final headerWidth = compact ? width / 7 : dayWidth;
      final days = [
        for (var i = 0; i < 7; i++)
          DateTime(widget.start.year, widget.start.month, widget.start.day + i),
      ];
      final allDay = List.generate(7, (_) => <Task>[]);
      for (final task in widget.tasks) {
        if (task.due?.isTimed != false) continue;
        final day = weekDayIndex(task, widget.start);
        if (day != null) allDay[day].add(task);
      }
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

      return Column(
        children: [
          SizedBox(
            height: 64,
            child: Row(
              children: [
                if (!compact && !rtl) const SizedBox(width: _gutter),
                for (final day in days)
                  SizedBox(
                    width: headerWidth,
                    child: _dayHeader(day, headerWidth, compact: compact),
                  ),
                if (!compact && rtl) const SizedBox(width: _gutter),
              ],
            ),
          ),
          if (compact)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.md),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      formatDate(
                        days[selectedIndex],
                        CalendarScope.of(context),
                        withWeekday: true,
                      ),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  MenvalIconButton(
                    tooltip: _showHours ? 'نمای فهرست روز' : 'نمای ساعتی روز',
                    onPressed: () => setState(() => _showHours = !_showHours),
                    icon: _showHours
                        ? Icons.view_agenda_outlined
                        : Icons.schedule,
                  ),
                ],
              ),
            ),
          if (compact && !_showHours)
            Expanded(
              child: _dayAgenda(
                days[selectedIndex],
                allDay[selectedIndex],
                blocks
                    .where((block) => block.dayIndex == selectedIndex)
                    .toList(),
              ),
            )
          else ...[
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
                  for (final day in visibleDays)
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
                      for (final day in visibleDays)
                        Positioned(
                          top: 0,
                          bottom: 80,
                          right: rtl
                              ? (compact ? 0 : day) * dayWidth + 3
                              : null,
                          left: rtl
                              ? null
                              : _gutter + (compact ? 0 : day) * dayWidth + 3,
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
                        if (!compact || placement.dayIndex == selectedIndex)
                          _event(
                            placement,
                            dayWidth,
                            scheme,
                            compact ? 0 : placement.dayIndex,
                          ),
                      if (visibleDays.contains(todayIndex))
                        Positioned(
                          top: timeY,
                          right: rtl
                              ? (compact ? 0 : todayIndex) * dayWidth
                              : null,
                          left: rtl
                              ? null
                              : _gutter + (compact ? 0 : todayIndex) * dayWidth,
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
        ],
      );
    },
  );

  Widget _dayAgenda(
    DateTime day,
    List<Task> allDay,
    List<WeekEventPlacement> blocks,
  ) {
    final theme = Theme.of(context);
    return ListView.separated(
      key: ValueKey('calendar-agenda-${dateKey(day)}'),
      padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, 80),
      itemCount: math.max(1, allDay.length + blocks.length),
      separatorBuilder: (_, _) => const SizedBox(height: Space.sm),
      itemBuilder: (context, index) {
        if (allDay.isEmpty && blocks.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Text(
              'برای این روز کاری یا رویدادی ثبت نشده',
              style: theme.textTheme.bodyMedium,
            ),
          );
        }
        final block = index < allDay.length
            ? null
            : blocks[index - allDay.length];
        final task = block == null ? allDay[index] : block.task;
        final event = block?.event;
        return SoftTile(
          radius: _controlRadius,
          depth: 3,
          onTap: event != null
              ? () => widget.onOpenEvent?.call(event)
              : () => widget.onOpenTask(task!),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.md,
            vertical: Space.sm,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event?.title ?? task!.title,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  block == null ? 'تمام‌روز' : _displayTime(block),
                  textDirection: block == null ? null : TextDirection.ltr,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _clock(int minute) => persianDigits(
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}',
  );

  String _displayTime(WeekEventPlacement block) {
    final start = _clock(block.startMinute);
    return block.event == null && block.task?.durationMinutes == null
        ? start
        : '$start–${_clock(block.endMinute)}';
  }

  Widget _allDayCell(DateTime day, List<Task> tasks) {
    if (tasks.isEmpty) return const SizedBox.shrink();
    final first = tasks.first;
    final multiple = tasks.length > 1;
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: SoftTile(
        radius: _controlRadius,
        depth: 2,
        padding: EdgeInsets.zero,
        key: ValueKey(
          multiple
              ? 'week-all-day-more-${dateKey(day)}'
              : 'week-all-day-${first.id}',
        ),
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

  Widget _dayHeader(DateTime day, double width, {required bool compact}) {
    final settings = CalendarScope.of(context);
    final theme = Theme.of(context);
    final selected = daysBetween(widget.selected, day) == 0;
    final content = SizedBox(
      width: math.max(0.0, width - (compact ? Space.xs : Space.md)),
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
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? theme.colorScheme.onPrimary : null,
                ),
              ),
              Text(
                persianDigits(
                  settings.isJalali
                      ? formatDate(day, settings).split(' ').first
                      : '${day.day}',
                ),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: selected ? theme.colorScheme.onPrimary : null,
                ),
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
            borderRadius: BorderRadius.circular(_controlRadius),
            onTap: () => widget.onSelectDay(day),
            child: selected
                ? Ink(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(_controlRadius),
                    ),
                    child: content,
                  )
                : content,
          ),
        ),
      ),
    );
  }

  Widget _event(
    WeekEventPlacement block,
    double dayWidth,
    ColorScheme scheme,
    int laneIndex,
  ) {
    const dayInset = 6.0;
    final laneWidth = (dayWidth - 2 * dayInset) / block.columns;
    final gap = math.min(4.0, laneWidth / 4);
    final top = block.startMinute / 60 * _hourHeight;
    final height = math.min(
      24 * _hourHeight - top,
      math.max(
        24.0,
        (block.endMinute - block.startMinute) / 60 * _hourHeight - 2,
      ),
    );
    final displayTime = _displayTime(block);
    final external = block.event?.readOnly == true;
    final color = block.task?.isCompleted == true
        ? scheme.onSurfaceVariant
        : block.task?.priority == TaskPriority.p1
        ? scheme.error
        : scheme.onSurface;
    final textColor = scheme.onSurfaceVariant;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final offset = laneIndex * dayWidth + block.column * laneWidth + dayInset;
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
        child: SoftTile(
          radius: _controlRadius,
          depth: 3,
          padding: EdgeInsets.zero,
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
                      color: color,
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
                      laneWidth < 100 ? _clock(block.startMinute) : displayTime,
                      maxLines: 1,
                      style: TextStyle(color: textColor, fontSize: 10),
                    ),
                  ),
              ],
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
