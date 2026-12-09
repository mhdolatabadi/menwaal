import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menval/app/app_theme.dart';
import 'package:menval/features/projects/data/project.dart';
import 'package:menval/features/tasks/data/task.dart';
import 'package:menval/features/tasks/presentation/due_tasks_view.dart';
import 'package:menval/features/tasks/presentation/task_detail_sheet.dart';
import 'package:menval/features/tasks/presentation/task_tile.dart';

import 'support/fake_tasks_api.dart';

const _inbox = Project(
  id: 'inbox',
  name: 'Inbox',
  isInbox: true,
  color: '#555555',
);

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Vazirmatn',
    )..addFont(rootBundle.load('assets/fonts/Vazirmatn-Regular.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  Future<void> pumpView(
    WidgetTester tester,
    FakeTasksApi api, {
    double width = 1024,
    bool dark = false,
    double scale = 1,
    GlobalKey? capture,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? MenvalTheme.dark() : MenvalTheme.light(),
          locale: const Locale('fa'),
          supportedLocales: const [Locale('fa')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: DueTasksView(
              view: DueView.today,
              api: api,
              token: () => 'fixture',
              projects: () => const [_inbox],
              onOpenProject: (_) {},
              showQuickCapture: false,
              hideHeader: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final dark in [false, true]) {
    testWidgets(
      'Today keeps desktop editor left of the list and protects draft $dark',
      (tester) async {
        final api = FakeTasksApi();
        final today = DateTime.now();
        api.seed(
          'inbox',
          'طرح منوال',
          dates: TaskDates(due: TaskDue.onDay(today)),
        );
        api.seed(
          'inbox',
          'گزارش پروژه',
          dates: TaskDates(due: TaskDue.onDay(today)),
        );
        final capture = GlobalKey();
        await pumpView(tester, api, dark: dark, capture: capture);
        await tester.tap(find.text('طرح منوال'));
        await tester.pumpAndSettle();
        final editor = find.byType(TaskDetailEditor);
        final row = find.text('گزارش پروژه');
        expect(editor, findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        expect(
          tester.getRect(editor).right,
          lessThan(tester.getRect(row).left),
        );
        await tester.enterText(
          find.byKey(const ValueKey('task-title')),
          'طرح نهایی',
        );
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.text('تغییرها ذخیره نشده‌اند'), findsOneWidget);
        await tester.tap(find.text('ادامهٔ ویرایش'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextFormField>(find.byKey(const ValueKey('task-title')))
              .controller!
              .text,
          'طرح نهایی',
        );
        await _capture(
          tester,
          capture,
          'compact-task-desktop-${dark ? 'dark' : 'light'}',
        );
        await tester.tap(find.text('ذخیره'));
        await tester.pumpAndSettle();
        expect(find.byType(TaskDetailEditor), findsNothing);
        expect(api.byTitle('طرح نهایی').title, 'طرح نهایی');
        await tester.tap(find.text('گزارش پروژه'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('task-title')),
          'تغییر موقت',
        );
        await tester.tap(find.text('طرح نهایی'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('دور ریختن'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextFormField>(find.byKey(const ValueKey('task-title')))
              .controller!
              .text,
          'طرح نهایی',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final width in [320.0, 375.0, 600.0, 1200.0]) {
    testWidgets('compact rows retain mixed text and completion at 2x $width', (
      tester,
    ) async {
      final api = FakeTasksApi();
      final now = DateTime.now();
      const title = 'بازبینی طراحی منوال / مراجعة المشروع / Menval interface';
      api.seed(
        'inbox',
        title,
        priority: TaskPriority.p1,
        dates: TaskDates(
          due: TaskDue.at(
            DateTime(now.year, now.month, now.day, 15, 30),
            'Asia/Tehran',
          ),
        ),
      );
      final capture = GlobalKey();
      await pumpView(tester, api, width: width, scale: 2, capture: capture);
      final row = find.byType(TaskTile);
      expect(row, findsOneWidget);
      final check = find.bySemanticsLabel('انجام «$title»، اولویت ۱');
      expect(tester.getSize(check).shortestSide, greaterThanOrEqualTo(48));
      expect(find.byType(TaskDateLabels), findsOneWidget);
      if (width == 320) {
        await _capture(tester, capture, 'compact-task-mobile-2x');
      }
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(api.byTitle(title).isCompleted, isTrue);
      await tester.tap(find.text('برگرداندن'));
      await tester.pumpAndSettle();
      expect(api.byTitle(title).isCompleted, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'dense rows retain checklist and full due metadata without a note preview',
    (tester) async {
      final task = Task(
        id: 'fixture',
        projectId: 'inbox',
        title: 'یادداشت قدیمی',
        description: 'متن محفوظ\n- [ ] مرحلهٔ اول',
        due: TaskDue.at(DateTime(2026, 12, 2, 15, 30), 'Asia/Tehran'),
        durationMinutes: 45,
        deadline: '2026-12-03',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TaskTile(
              task: task,
              dense: true,
              onOpen: () {},
              onToggle: () {},
            ),
          ),
        ),
      );
      expect(find.byType(TaskDateLabels), findsOneWidget);
      expect(find.textContaining('متن محفوظ'), findsNothing);
      // Noninteractive metadata joins the tappable row's semantics label.
      expect(find.bySemanticsLabel(RegExp('چک‌لیست: ۰ از ۱')), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (Platform.environment['CAPTURE_GLASS_UI'] != '1') return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('.impeccable/review/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
