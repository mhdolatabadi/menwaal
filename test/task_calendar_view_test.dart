import 'dart:async';

import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/features/calendar/task_calendar_view.dart';
import 'package:menwaal/features/calendar/task_month_view.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/soft.dart';

void main() {
  Widget app(CalendarTaskLoader loader) => MaterialApp(
    home: CalendarScope(
      settings: CalendarSettings(),
      child: TaskCalendarView(
        loadTasks: loader,
        now: () => DateTime(2026, 11, 23),
      ),
    ),
  );

  testWidgets('week shows timed and all-day work across seven dates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        (from, to) async => [
          Task(
            id: 'a',
            projectId: 'inbox',
            title: 'کار دوشنبه',
            due: TaskDue.onDay(DateTime(2026, 11, 23)),
          ),
          Task(
            id: 'b',
            projectId: 'inbox',
            title: 'کار سه‌شنبه',
            due: TaskDue.onDay(DateTime(2026, 11, 24)),
          ),
          Task(
            id: 'meeting',
            projectId: 'inbox',
            title: 'جلسهٔ فنی',
            due: TaskDue.at(DateTime(2026, 11, 23, 12), 'UTC'),
            durationMinutes: 90,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('week-all-day-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('week-all-day-b')), findsOneWidget);
    final timed = find.byKey(const ValueKey('week-timed-meeting-2'));
    final allDay = find.byKey(const ValueKey('week-all-day-a'));
    final lane = find.byKey(const ValueKey('week-time-lane-2026-11-23'));
    expect(timed, findsOneWidget);
    expect(
      tester.widget<SoftTile>(timed).radius,
      tester.widget<SoftTile>(allDay).radius,
    );
    expect(tester.widget<SoftTile>(timed).color, isNull);
    expect(
      tester.getRect(timed).left - tester.getRect(lane).left,
      greaterThan(0),
    );
    expect(
      tester.getRect(lane).right - tester.getRect(timed).right,
      greaterThan(0),
    );
    await tester.tap(find.byKey(const ValueKey('week-day-2026-11-24')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('week-all-day-a')));
    await tester.pumpAndSettle();
    expect(find.text('بستن'), findsOneWidget);
  });

  testWidgets('all-day overflow exposes hidden tasks on narrow RTL screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        (from, to) async => [
          for (var i = 0; i < 12; i++)
            Task(
              id: 'all-day-$i',
              projectId: 'inbox',
              title: 'کار تمام‌روز $i',
              due: TaskDue.onDay(DateTime(2026, 11, 23)),
            ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final overflow = find.byKey(const ValueKey('week-all-day-more-2026-11-23'));
    expect(overflow, findsOneWidget);
    expect(tester.getSize(overflow).height, inInclusiveRange(48, 64));
    await tester.tap(overflow);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('کار تمام‌روز 11'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.text('کار تمام‌روز 11'));
    await tester.pumpAndSettle();
    expect(find.text('بستن'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overnight blocks announce their own visible time segments', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        (from, to) async => [
          Task(
            id: 'overnight',
            projectId: 'inbox',
            title: 'کار شبانه',
            due: TaskDue.at(DateTime(2026, 11, 22, 23, 30), 'UTC'),
            durationMinutes: 120,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('week-timed-overnight-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('week-timed-overnight-2')),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'کار شبانه، ۲۳:۳۰–۲۴:۰۰',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'کار شبانه، ۰۰:۰۰–۰۱:۳۰',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching to month keeps the calendar as a native Menval view', (
    tester,
  ) async {
    await tester.pumpWidget(app((from, to) async => []));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ماه'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskMonthView), findsOneWidget);
    await tester.tap(find.text('هفته'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskMonthView), findsNothing);
  });

  testWidgets('month task opens the same detail sheet as week view', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        (from, to) async => [
          Task(
            id: 'month-detail',
            projectId: 'inbox',
            title: 'جزئیات کار ماه',
            due: TaskDue.onDay(DateTime(2026, 11, 23)),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ماه'));
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('month-task-month-detail'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('بستن'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stale previous-week response never replaces new week', (
    tester,
  ) async {
    final first = Completer<List<Task>>();
    var calls = 0;
    await tester.pumpWidget(
      app((from, to) {
        calls++;
        if (calls == 1) return first.future;
        return Future.value([
          Task(
            id: 'new',
            projectId: 'inbox',
            title: 'کار هفته جدید',
            due: TaskDue.onDay(DateTime(2026, 11, 30)),
          ),
        ]);
      }),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('هفتهٔ بعد'));
    await tester.pumpAndSettle();
    expect(find.text('کار هفته جدید'), findsOneWidget);
    first.complete([
      Task(
        id: 'old',
        projectId: 'inbox',
        title: 'دادهٔ قدیمی',
        due: TaskDue.onDay(DateTime(2026, 11, 23)),
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('دادهٔ قدیمی'), findsNothing);
    expect(find.text('کار هفته جدید'), findsOneWidget);
  });

  testWidgets('narrow RTL layout does not overflow and keeps today controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app((from, to) async => []));
    await tester.pumpAndSettle();
    expect(find.text('تمام‌روز'), findsOneWidget);
    expect(find.text('امروز'), findsOneWidget);
    final daySelector = find.byKey(const ValueKey('week-day-2026-11-23'));
    expect(daySelector, findsOneWidget);
    expect(tester.getSize(daySelector).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
}
