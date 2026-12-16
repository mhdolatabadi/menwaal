import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:menwaal/features/tasks/presentation/project_tasks_view.dart';
import 'package:menwaal/features/tasks/presentation/task_detail_sheet.dart';

import 'package:menwaal/features/tasks/presentation/task_tile.dart';

import 'support/fake_tasks_api.dart';

const _work = Project(id: 'p1', name: 'کار', color: '#2563eb');
const _home = Project(id: 'p2', name: 'خانه', color: '#16a34a');

void main() {
  late FakeTasksApi api;

  Future<void> pumpView(
    WidgetTester tester, {
    Project project = _work,
    Size size = const Size(400, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: ProjectTasksView(
              project: project,
              api: api,
              token: () => 'token',
              moveTargets: () => const [_work, _home],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() => api = FakeTasksApi());

  for (final changeText in [false, true]) {
    testWidgets('pending add preserves newer draft: $changeText', (
      tester,
    ) async {
      final delayed = _DelayedTasksApi();
      api = delayed;
      await pumpView(tester);
      await tester.enterText(find.byType(TextField), 'کار نخست');
      await tester.pump();
      final pending = Completer<void>();
      delayed.pendingCreate = pending;
      await tester.tap(find.byTooltip('افزودن کار'));
      await tester.pump();
      if (changeText) {
        await tester.enterText(find.byType(TextField), 'کار بعدی');
      }
      await tester.tap(find.byTooltip('اولویت: اولویت ۴'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('اولویت ۲').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // A second submission cannot race the pending request.
      await tester.tap(find.byType(TextField));
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      pending.complete();
      await tester.pumpAndSettle();
      expect(api.all.length, 1);
      expect(api.byTitle('کار نخست').priority, TaskPriority.p4);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        changeText ? 'کار بعدی' : 'کار نخست',
      );
      expect(find.byTooltip('اولویت: اولویت ۲'), findsOneWidget);
      await tester.tap(find.byTooltip('افزودن کار'));
      await tester.pumpAndSettle();
      expect(api.all.length, 2);
      expect(api.all.last.priority, TaskPriority.p2);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('empty and ready send action keep a 48dp hit target', (
    tester,
  ) async {
    await pumpView(tester);
    for (final text in ['', 'کار تازه']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byTooltip('افزودن کار'));
      expect(rect.width, greaterThanOrEqualTo(48));
      expect(rect.height, greaterThanOrEqualTo(48));
    }
  });

  for (final fail in [false, true]) {
    testWidgets('compact empty reload preserves draft and priority: $fail', (
      tester,
    ) async {
      final delayed = _DelayedTasksApi();
      api = delayed;
      await pumpView(tester, size: const Size(700, 200));
      await tester.tap(find.byTooltip('اولویت: اولویت ۴'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('اولویت ۲').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField, skipOffstage: false),
        'پیش‌نویس',
      );
      await tester.ensureVisible(find.byTooltip('نمایش انجام‌شده‌ها'));
      await tester.pumpAndSettle();
      final reload = Completer<void>();
      delayed.pending = reload;
      if (fail) delayed.failNext = Exception('offline');
      await tester.tap(find.byTooltip('نمایش انجام‌شده‌ها'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byType(TextField, skipOffstage: false))
            .controller!
            .text,
        'پیش‌نویس',
      );
      expect(
        find.byTooltip('اولویت: اولویت ۲', skipOffstage: false),
        findsOneWidget,
      );
      reload.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byType(TextField, skipOffstage: false))
            .controller!
            .text,
        'پیش‌نویس',
      );
      expect(
        find.byTooltip('اولویت: اولویت ۲', skipOffstage: false),
        findsOneWidget,
      );
      if (fail) {
        await tester.ensureVisible(find.text('تلاش دوباره'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('تلاش دوباره'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byType(TextField, skipOffstage: false))
              .controller!
              .text,
          'پیش‌نویس',
        );
      }
      await tester.ensureVisible(find.byType(TextField, skipOffstage: false));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(api.byTitle('پیش‌نویس').priority, TaskPriority.p2);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('quick add needs one field and one action', (tester) async {
    await pumpView(tester);

    expect(find.text('هنوز کاری در «کار» نیست.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'خرید نان');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();

    expect(find.text('خرید نان'), findsOneWidget);
    expect(api.byTitle('خرید نان').projectId, 'p1');
    // The field is cleared for the next task.
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('send stays disabled until there is text', (tester) async {
    await pumpView(tester);
    IconButton send() => tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('افزودن کار'),
        matching: find.byType(IconButton),
      ),
    );
    expect(send().onPressed, isNull);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(send().onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'نان');
    await tester.pump();
    expect(send().onPressed, isNotNull);
  });

  testWidgets('quick add can set a priority', (tester) async {
    await pumpView(tester);

    await tester.tap(find.byTooltip('اولویت: اولویت ۴'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اولویت ۱').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Urgent');
    await tester.pump();
    await tester.tap(find.byTooltip('افزودن کار'));
    await tester.pumpAndSettle();

    expect(api.byTitle('Urgent').priority, TaskPriority.p1);
  });

  testWidgets('completion is silent and tasks can still be reopened', (
    tester,
  ) async {
    api.seed('p1', 'A');
    await pumpView(tester);

    await tester.tap(find.bySemanticsLabel('انجام «A»'));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsNothing);
    expect(api.byTitle('A').isCompleted, isTrue);
    expect(find.byTooltip('نمایش انجام‌شده‌ها').hitTestable(), findsOneWidget);

    await tester.tap(find.byTooltip('نمایش انجام‌شده‌ها'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('برگرداندن «A»'));
    await tester.pumpAndSettle();

    expect(api.byTitle('A').isCompleted, isFalse);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('show completed lists done tasks under a heading', (
    tester,
  ) async {
    api.seed('p1', 'Open');
    api.seed('p1', 'Done', completed: true);
    await pumpView(tester);

    expect(find.text('Done'), findsNothing);

    await tester.tap(find.byTooltip('نمایش انجام‌شده‌ها'));
    await tester.pumpAndSettle();

    expect(find.text('انجام‌شده'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('open and completed task lists use inset sliver wells', (
    tester,
  ) async {
    api.seed('p1', 'Open');
    api.seed('p1', 'Done', completed: true);
    await pumpView(tester);

    expect(find.byType(SoftSliverWell), findsOneWidget);
    await tester.tap(find.byTooltip('نمایش انجام‌شده‌ها'));
    await tester.pumpAndSettle();
    expect(find.byType(SoftSliverWell), findsNWidgets(2));
  });

  testWidgets('completed tasks reveal older items in batches', (tester) async {
    for (var index = 0; index < 12; index++) {
      api.seed('p1', 'Done $index', completed: true);
    }
    await pumpView(tester, size: const Size(400, 1400));

    final completedRows = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key as ValueKey<String>).value.startsWith('done-'),
    );
    await tester.tap(find.byTooltip('نمایش انجام‌شده‌ها'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('پنهان کردن انجام‌شده‌ها'), findsOneWidget);
    expect(completedRows, findsNWidgets(5));

    await tester.tap(find.text('نمایش کارهای قدیمی‌تر'));
    await tester.pumpAndSettle();
    expect(completedRows, findsNWidgets(10));

    await tester.tap(find.byTooltip('پنهان کردن انجام‌شده‌ها'));
    await tester.pumpAndSettle();
    expect(completedRows, findsNothing);
    await tester.tap(find.byTooltip('نمایش انجام‌شده‌ها'));
    await tester.pumpAndSettle();
    expect(completedRows, findsNWidgets(5));
  });

  testWidgets('sorts siblings while preserving saved manual order', (
    tester,
  ) async {
    final parent = api.seed(
      'p1',
      'الف',
      dates: TaskDates(
        due: TaskDue.onDay(DateTime(2026, 12, 14)),
        deadline: '2026-12-13',
      ),
    );
    api.seed('p1', 'زیرکار', parent: parent);
    api.seed(
      'p1',
      'ب',
      priority: TaskPriority.p1,
      dates: TaskDates(
        due: TaskDue.onDay(DateTime(2026, 12, 12)),
        deadline: '2026-12-15',
      ),
    );
    api.seed('p1', 'بدون ددلاین');
    await pumpView(tester, size: const Size(320, 740));

    List<String> titles() => tester
        .widgetList<TaskTile>(find.byType(TaskTile))
        .map((tile) => tile.task.title)
        .toList();
    Finder sortOption(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (widget) => widget is CheckedPopupMenuItem,
      ),
    );

    expect(titles(), ['الف', 'زیرکار', 'ب', 'بدون ددلاین']);

    await tester.tap(find.byTooltip('مرتب‌سازی: دستی'));
    await tester.pumpAndSettle();
    await tester.tap(sortOption('اولویت'));
    await tester.pumpAndSettle();
    expect(titles(), ['ب', 'الف', 'زیرکار', 'بدون ددلاین']);
    expect(find.byTooltip('جابه‌جا کردن'), findsNothing);

    await tester.tap(find.byTooltip('مرتب‌سازی: اولویت'));
    await tester.pumpAndSettle();
    await tester.tap(sortOption('تاریخ ددلاین'));
    await tester.pumpAndSettle();
    expect(titles(), ['الف', 'زیرکار', 'ب', 'بدون ددلاین']);

    await tester.tap(find.byTooltip('مرتب‌سازی: تاریخ ددلاین'));
    await tester.pumpAndSettle();
    await tester.tap(sortOption('دستی'));
    await tester.pumpAndSettle();
    expect(titles(), ['الف', 'زیرکار', 'ب', 'بدون ددلاین']);
    expect(api.reorders, isEmpty);
  });

  testWidgets('the detail sheet edits, moves and deletes with undo', (
    tester,
  ) async {
    final a = api.seed('p1', 'A');
    await api.updateTask('token', a.id, const TaskDraft(description: 'جزئیات'));
    api.seed('p1', 'B');
    await pumpView(tester);

    await tester.tap(find.text('A'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('task-title')), 'A2');
    expect(find.widgetWithText(TextFormField, 'توضیحات'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(PriorityPicker),
        matching: find.byType(PopupMenuButton<TaskPriority>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(TaskPriority.p2.label));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ذخیره'));
    await tester.pumpAndSettle();

    expect(find.text('A2'), findsOneWidget);
    expect(api.byTitle('A2').description, 'جزئیات');
    expect(api.byTitle('A2').priority, TaskPriority.p2);

    // Move B to «خانه».
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('خانه').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('ذخیره'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ذخیره'));
    await tester.pumpAndSettle();

    expect(find.text('B'), findsNothing);
    expect(api.byTitle('B').projectId, 'p2');

    // Delete A2, then undo.
    await tester.tap(find.text('A2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حذف کار'));
    await tester.pumpAndSettle();

    expect(find.text('A2'), findsNothing);
    expect(find.text('«A2» حذف شد.'), findsOneWidget);

    await tester.tap(find.text('برگرداندن'));
    await tester.pumpAndSettle();
    expect(find.text('A2'), findsOneWidget);
  });

  testWidgets('a folder explains that it holds projects only', (tester) async {
    await pumpView(
      tester,
      project: const Project(
        id: 'f1',
        name: 'Folder',
        color: '#2563eb',
        kind: ProjectKind.folder,
      ),
    );

    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('پوشه فقط پروژه نگه می‌دارد'), findsOneWidget);
  });

  testWidgets('a narrow screen with the keyboard keeps the last task visible', (
    tester,
  ) async {
    for (var i = 0; i < 12; i++) {
      api.seed('p1', 'کار شمارهٔ $i با عنوانی بلند که باید در دو خط بشکند');
    }
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await pumpView(tester, size: const Size(320, 640));
    expect(tester.takeException(), isNull);

    // Scroll to the very end: the last task must sit fully above the
    // quick-add bar, not behind it.
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, -5000),
      3000,
    );
    await tester.pumpAndSettle();
    final last = find.textContaining('کار شمارهٔ 11');
    final lastBottom = tester.getBottomLeft(last).dy;
    final quickAddTop = tester.getTopLeft(find.byType(TextField)).dy;
    expect(lastBottom, lessThanOrEqualTo(quickAddTop));
  });
}

class _DelayedTasksApi extends FakeTasksApi {
  Completer<void>? pending;
  Completer<void>? pendingCreate;

  @override
  Future<Task> createTask(String token, TaskDraft draft) async {
    final wait = pendingCreate;
    pendingCreate = null;
    if (wait != null) await wait.future;
    return super.createTask(token, draft);
  }

  @override
  Future<List<Task>> listTasks(
    String token,
    String projectId, {
    bool showCompleted = false,
  }) async {
    final wait = pending;
    pending = null;
    if (wait != null) await wait.future;
    return super.listTasks(token, projectId, showCompleted: showCompleted);
  }
}
