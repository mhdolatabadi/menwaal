import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:menval/core/settings/start_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menval/app/app_theme.dart';
import 'package:menval/app/surfaces.dart';
import 'package:menval/features/home/home_screen.dart';
import 'package:menval/features/projects/application/projects_controller.dart';
import 'package:menval/features/projects/data/project.dart';
import 'package:menval/features/tasks/data/task.dart';
import 'package:menval/features/tasks/presentation/project_tasks_view.dart';
import 'package:menval/features/tasks/presentation/task_detail_sheet.dart';

import 'support/fake_projects_api.dart';
import 'support/fake_tasks_api.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('Vazirmatn')
      ..addFont(rootBundle.load('assets/fonts/Vazirmatn-Regular.ttf'));
    await font.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  for (final layout in [
    ('phone', const Size(375, 760), false, 1.0),
    ('phone-dark-large', const Size(320, 760), true, 2.0),
    ('desktop', const Size(1440, 900), false, 1.0),
    ('desktop-dark', const Size(1440, 900), true, 1.0),
    ('landscape', const Size(700, 375), false, 1.0),
    ('landscape-ime', const Size(700, 375), false, 1.0),
  ]) {
    testWidgets('layout, editor, today and focus: ${layout.$1}', (
      tester,
    ) async {
      tester.view.physicalSize = layout.$2;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = FakeTasksApi();
      final today = DateTime.now();
      api.seed(
        'inbox',
        'ادامهٔ مطالعهٔ کتاب',
        priority: TaskPriority.p1,
        dates: TaskDates(due: TaskDue.onDay(today)),
      );
      api.seed(
        'inbox',
        'مرور یادداشت‌ها',
        priority: TaskPriority.p3,
        dates: TaskDates(
          due: TaskDue.onDay(today.add(const Duration(days: 1))),
        ),
      );
      api.seed('inbox', 'خرید نان');
      final projects = ProjectsController(
        api: FakeProjectsApi(
          projects: const [
            Project(
              id: 'inbox',
              name: 'صندوق ورودی',
              isInbox: true,
              color: '#0F8B7C',
            ),
            Project(id: 'work', name: 'کار', color: '#2563eb'),
            Project(id: 'home', name: 'خانه', color: '#16a34a'),
          ],
        ),
        token: () => 'token',
      );
      final captureKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            // As the app ships: Persian, so sheets and menus are RTL too.
            locale: const Locale('fa'),
            supportedLocales: const [Locale('fa')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: layout.$3 ? MenvalTheme.dark() : MenvalTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(layout.$4),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: HomeScreen(
              startView: StartView(value: StartView.inbox),
              email: 'demo@example.com',
              projects: projects,
              tasksApi: api,
              token: () => 'token',
              onLogout: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (layout.$1 == 'landscape-ime') {
        await tester.tap(find.byKey(const ValueKey('menval-create-fab')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('inline-task-title')),
          'پیش‌نویس محفوظ',
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 160);
        await tester.pumpAndSettle();
        expect(find.text('پیش‌نویس محفوظ'), findsOneWidget);
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = const FakeViewPadding();
        await tester.tap(find.byTooltip('بستن افزودن کار'));
        await tester.pumpAndSettle();
      }
      // Panels never nest.
      expect(
        find.descendant(of: find.byType(Panel), matching: find.byType(Panel)),
        findsNothing,
      );
      final taskList = find
          .descendant(
            of: find.byType(ProjectTasksView),
            matching: find.byType(Scrollable),
          )
          .first;
      if (layout.$1 != 'landscape-ime') {
        // The bar names the project wherever the list is.
        expect(find.text('صندوق ورودی'), findsWidgets);
        // The last task scrolls clear of the capture bar.
        final last = find.text('خرید نان');
        await tester.scrollUntilVisible(last, 80, scrollable: taskList);
        await tester.drag(taskList, const Offset(0, -400));
        await tester.pumpAndSettle();
        final lastRect = tester.getRect(last);
        final compact = layout.$2.width < sidebarBreakpoint;
        final capture = tester.getRect(
          compact
              ? find.byKey(const ValueKey('menval-create-fab'))
              : find.byTooltip('کار جدید'),
        );
        if (compact) {
          expect(lastRect.bottom, lessThanOrEqualTo(capture.top));
        } else {
          expect(lastRect.overlaps(capture), isFalse);
          expect(lastRect.bottom, lessThanOrEqualTo(layout.$2.height));
        }
        expect(last.hitTestable(), findsOneWidget);
        await tester.drag(taskList, const Offset(0, 800));
        await tester.pumpAndSettle();
      }
      if (layout.$2.width >= sidebarBreakpoint) {
        expect(find.byKey(const ValueKey('inline-task-title')), findsNothing);
      }
      await _capture(tester, captureKey, layout.$1);
      if (layout.$1 == 'landscape-ime') {
        await tester.scrollUntilVisible(
          find.text('ادامهٔ مطالعهٔ کتاب'),
          60,
          scrollable: taskList,
        );
        await tester.pumpAndSettle();
        await _capture(tester, captureKey, '${layout.$1}-tasks');
      }
      await tester.ensureVisible(find.text('ادامهٔ مطالعهٔ کتاب'));
      await tester.tap(find.text('ادامهٔ مطالعهٔ کتاب'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskDetailEditor), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (layout.$1 == 'phone-dark-large') {
        final picker = find.byType(PopupMenuButton<TaskPriority>);
        await tester.ensureVisible(picker);
        await tester.pumpAndSettle();
        final trigger = tester.getSize(picker);
        expect(trigger.width, greaterThanOrEqualTo(48));
        expect(trigger.height, greaterThanOrEqualTo(48));
        await tester.tap(picker);
        await tester.pumpAndSettle();
        for (final priority in TaskPriority.values) {
          final option = find.widgetWithText(
            PopupMenuItem<TaskPriority>,
            priority.label,
          );
          expect(tester.getSize(option).height, greaterThanOrEqualTo(48));
        }
        await tester.tap(find.text(TaskPriority.p2.label));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('ذخیره'));
      await tester.pumpAndSettle();
      await _capture(tester, captureKey, '${layout.$1}-editor');
      await tester.enterText(
        find.byKey(const ValueKey('task-title')),
        'عنوان جدید',
      );
      await tester.ensureVisible(find.text('ذخیره'));
      await tester.tap(find.text('ذخیره'));
      await tester.pumpAndSettle();
      expect(api.byTitle('عنوان جدید').title, 'عنوان جدید');
      if (layout.$1 == 'phone-dark-large') {
        expect(api.byTitle('عنوان جدید').priority, TaskPriority.p2);
      }
      expect(find.byType(TaskDetailEditor), findsNothing);
      expect(tester.takeException(), isNull);
      // Today and focus lay out without overflow too.
      final compact = layout.$2.width < sidebarBreakpoint;
      if (compact) {
        await tester.tap(find.byKey(const ValueKey('approved-nav-0')));
      } else {
        await tester.tap(find.byKey(const ValueKey('desktop-nav-0')));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _capture(tester, captureKey, '${layout.$1}-today');
      if (compact) {
        await tester.tap(find.byKey(const ValueKey('menval-wordmark')));
      } else {
        await tester.tap(find.byTooltip('ابزارها و پروژه‌ها'));
      }
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.widgetWithText(ListTile, 'تمرکز'),
        80,
        scrollable: find
            .descendant(
              of: find.byType(Drawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'تمرکز'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _capture(tester, captureKey, '${layout.$1}-focus');
      await tester.pumpWidget(const SizedBox());
      projects.dispose();
    });
  }
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (Platform.environment['CAPTURE_GLASS_UI'] != '1') return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final picture = await boundary.toImage(pixelRatio: 1);
    final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
    final file = File('.impeccable/review/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    picture.dispose();
  });
}
