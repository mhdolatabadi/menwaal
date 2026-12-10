import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:menwaal/features/tasks/presentation/due_picker.dart';

void main() {
  testWidgets('date and precise time are edited in the same sheet', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CalendarScope(
          settings: CalendarSettings(),
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDuePicker(
                  context,
                  initial: const TaskDates(),
                  now: DateTime(2026, 11, 25),
                ),
                child: const Text('باز کردن'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('باز کردن'));
    await tester.pumpAndSettle();
    expect(find.text('تاریخ و ساعت'), findsOneWidget);
    expect(find.byType(DuePicker), findsOneWidget);

    await tester.tap(find.text('امروز'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('افزودن ساعت'));
    await tester.tap(find.text('افزودن ساعت'));
    await tester.pumpAndSettle();

    expect(find.byType(DuePicker), findsOneWidget);
    expect(find.byType(TimePickerDialog), findsNothing);
    expect(find.byType(DropdownButton<int>), findsNWidgets(2));
    expect(find.text('حذف ساعت'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('date picker keeps confirmation above system insets', (
    tester,
  ) async {
    const size = Size(400, 640);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(bottom: 32);
    tester.view.padding = const FakeViewPadding(bottom: 32);
    addTearDown(tester.view.reset);
    final settings = CalendarSettings();
    addTearDown(settings.dispose);
    final day = DateTime(2026, 11, 25);
    DateTime? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: CalendarScope(
          settings: settings,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await showCalendarDayPicker(context, initial: day);
                },
                child: const Text('باز کردن'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('باز کردن'));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'تأیید');
    expect(tester.getRect(confirm).bottom, lessThanOrEqualTo(size.height - 32));

    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    tester.view.padding = const FakeViewPadding();
    await tester.pumpAndSettle();
    expect(
      tester.getRect(confirm).bottom,
      lessThanOrEqualTo(size.height - 220),
    );
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(selected, day);
  });
}
