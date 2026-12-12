import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/app_theme.dart';
import 'package:menwaal/app/controls.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/app/spacing.dart';
import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/core/settings/theme_preferences.dart';
import 'package:menwaal/features/calendar/calendar_events_controller.dart';
import 'package:menwaal/features/habits/habit.dart';
import 'package:menwaal/features/habits/habits_controller.dart';
import 'package:menwaal/features/home/home_screen.dart';
import 'package:menwaal/features/projects/application/projects_controller.dart';
import 'package:menwaal/features/search/search.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:menwaal/features/tasks/presentation/project_tasks_view.dart';
import 'package:menwaal/features/tasks/presentation/task_detail_sheet.dart';
import 'package:menwaal/features/tasks/presentation/task_tile.dart';
import 'support/fake_habits_api.dart';
import 'support/fake_projects_api.dart';
import 'support/fake_tasks_api.dart';

class _WorkspaceApi extends FakeTasksApi
    implements HabitsApi, SearchApi, CalendarEventsApi {
  final habits = FakeHabitsApi();
  @override
  Future<Map<String, dynamic>> habitRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => habits.habitRequest(token, method, path, body: body);
  @override
  Future<Map<String, dynamic>> searchRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async => {'filters': <Object>[], 'tasks': <Object>[]};
  @override
  Future<Map<String, dynamic>> eventRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async => {'events': <Object>[]};
}

void main() {
  setUpAll(() async {
    final textFonts = FontLoader('Vazirmatn');
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      textFonts.addFont(rootBundle.load('assets/fonts/Vazirmatn-$weight.ttf'));
    }
    await textFonts.load();
    final iconFont = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await iconFont.load();
  });

  Future<(_WorkspaceApi, GlobalKey)> pump(
    WidgetTester tester,
    Size size,
    bool dark, {
    double scale = 1,
    int extraTasks = 0,
    bool seedTasks = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _WorkspaceApi();
    final now = DateTime.now();
    DateTime at(int hour) => DateTime(now.year, now.month, now.day, hour);
    if (seedTasks) {
      for (final (title, hour) in [
        ('مرور طراحی منوال', 9),
        ('گزارش پروژه', 11),
        ('مطالعه DDIA', 20),
      ]) {
        api.seed(
          'inbox',
          title,
          dates: TaskDates(
            due: TaskDue.at(at(hour), 'Asia/Tehran'),
            durationMinutes: 60,
          ),
        );
      }
    }
    for (var index = 0; index < extraTasks; index++) {
      api.seed('inbox', 'کار نمونهٔ $index');
    }
    for (final name in ['مطالعه', 'ورزش', 'نوشتن', 'پیاده‌روی']) {
      api.habits.seed(
        name,
        entries: {dayKey(epochDay(now)): 1, dayKey(epochDay(now) - 2): 1},
      );
    }
    final projects = ProjectsController(
      api: FakeProjectsApi(),
      token: () => 'fixture',
    );
    final preferences = ThemePreferences(
      mode: dark ? ThemeMode.dark : ThemeMode.light,
    );
    addTearDown(projects.dispose);
    addTearDown(preferences.dispose);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('fa'),
          supportedLocales: const [Locale('fa')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: dark ? MenvalTheme.dark() : MenvalTheme.light(),
          builder: (context, child) => CalendarScope(
            settings: CalendarSettings(),
            child: ThemePreferencesScope(
              preferences: preferences,
              child: MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
            ),
          ),
          home: HomeScreen(
            email: 'fixture@example.com',
            onLogout: () {},
            projects: projects,
            tasksApi: api,
            token: () => 'fixture',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (api, key);
  }

  testWidgets('desktop add task follows the empty state and saves', (
    tester,
  ) async {
    final (api, _) = await pump(
      tester,
      const Size(1024, 768),
      true,
      seedTasks: false,
    );
    final empty = find.text('با دکمهٔ + اولین کار را اضافه کنید.');
    final add = find.byTooltip('کار جدید').hitTestable();
    final gap = tester.getRect(add).top - tester.getRect(empty).bottom;
    expect(gap, inInclusiveRange(Space.lg, 2 * Space.xxl));

    await tester.tap(add);
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('inline-task-title')).hitTestable();
    await tester.enterText(title, 'اولین کار');
    await tester.tap(find.byKey(const ValueKey('inline-task-submit')));
    await tester.pumpAndSettle();

    expect(api.byTitle('اولین کار').projectId, 'inbox');
    expect(empty, findsNothing);
    expect(find.text('اولین کار').hitTestable(), findsOneWidget);
    expect(title, findsOneWidget);
  });

  testWidgets('desktop add task follows a short list', (tester) async {
    await pump(tester, const Size(1440, 900), false);
    final add = find.byTooltip('کار جدید').hitTestable();
    final lastTask = find.byType(TaskTile).last;
    final gap = tester.getRect(add).top - tester.getRect(lastTask).bottom;
    expect(gap, inInclusiveRange(Space.sm, Space.xl));
  });

  testWidgets('desktop add task stays visible while scrolling', (tester) async {
    final (api, _) = await pump(
      tester,
      const Size(1440, 900),
      false,
      extraTasks: 40,
    );
    final add = find.byTooltip('کار جدید').hitTestable();
    final list = find
        .descendant(
          of: find.byType(ProjectTasksView),
          matching: find.byType(Scrollable),
        )
        .first;
    expect(find.text('کار نمونهٔ 39'), findsNothing);
    expect(add, findsOneWidget);
    for (final control in [
      add,
      find.byTooltip('نمایش بورد'),
      find.byTooltip('نمایش انجام‌شده‌ها'),
    ]) {
      expect(tester.getSize(control), const Size(48, 48));
    }
    final well = tester.widget<SoftSliverWell>(find.byType(SoftSliverWell));
    expect(well.radius, Soft.controlRadius);
    final row = find.ancestor(
      of: find.byType(TaskTile).first,
      matching: find.byType(SoftTile),
    );
    expect(tester.widget<SoftTile>(row).radius, well.radius);
    final firstRow = tester.getRect(find.byType(TaskTile).at(0));
    final secondRow = tester.getRect(find.byType(TaskTile).at(1));
    expect(secondRow.top - firstRow.bottom, 2 * Space.xs);
    final position = tester.getCenter(add);

    await tester.drag(list, const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(0));
    expect(tester.getCenter(add), position);

    await tester.tap(add);
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('inline-task-title')).hitTestable();
    expect(title, findsOneWidget);
    await tester.enterText(title, 'کار جدید از پایین فهرست');
    await tester.tap(find.byKey(const ValueKey('inline-task-submit')));
    await tester.pumpAndSettle();
    expect(api.byTitle('کار جدید از پایین فهرست').projectId, 'inbox');
    expect(title, findsOneWidget);
  });

  testWidgets(
    'desktop opens details beside the list and protects editor drafts',
    (tester) async {
      final (api, key) = await pump(tester, const Size(1440, 900), false);
      await tester.tap(find.text('مرور طراحی منوال'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskDetailEditor), findsOneWidget);
      expect(find.byType(ModalBarrier).hitTestable(), findsNothing);
      final editorTitle = tester.widget<TextFormField>(
        find.byKey(const ValueKey('task-title')),
      );
      final titleField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('task-title')),
          matching: find.byType(TextField),
        ),
      );
      final property = tester.widget<Text>(find.text('اولویت'));
      final rowTitle = tester.widget<Text>(
        find.descendant(
          of: find.byType(TaskTile).first,
          matching: find.text('مرور طراحی منوال'),
        ),
      );
      expect(editorTitle.controller!.text, rowTitle.data);
      expect(
        titleField.style!.fontSize,
        greaterThan(property.style!.fontSize!),
      );
      expect(property.style!.fontSize, rowTitle.style!.fontSize);
      final listRow = tester.getRect(find.byType(TaskTile).first);
      final editor = tester.getRect(find.byType(TaskDetailEditor));
      expect(editor.right, lessThanOrEqualTo(listRow.left));
      expect(find.byType(TaskTile).first.hitTestable(), findsOneWidget);
      expect(
        tester.getSize(find.byType(TaskDetailEditor)).width,
        lessThanOrEqualTo(640),
      );
      await tester.enterText(
        find.byKey(const ValueKey('task-title')),
        'پیش‌نویس طراحی API و مستندات فنی بخش همگام‌سازی',
      );
      await tester.pumpAndSettle();
      await _capture(tester, key, 'workspace-detail-draft-1440-light');
      await tester.tap(find.byTooltip('بستن ویرایشگر'));
      await tester.pumpAndSettle();
      expect(find.text('تغییرها ذخیره نشده‌اند'), findsOneWidget);
      await tester.tap(find.text('ادامهٔ ویرایش'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('task-title')))
            .controller!
            .text,
        'پیش‌نویس طراحی API و مستندات فنی بخش همگام‌سازی',
      );
      await tester.tap(find.byTooltip('بستن ویرایشگر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('دور ریختن'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskDetailEditor), findsNothing);
      await tester.tap(find.byTooltip('کار جدید'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('inline-task-title')),
        'کار تازه',
      );
      await tester.pumpAndSettle();
      await _capture(tester, key, 'workspace-inline-after-detail-1440-light');
      await tester.tap(find.byKey(const ValueKey('inline-task-submit')));
      await tester.pumpAndSettle();
      expect(api.all, hasLength(4));
      expect(find.text('کار تازه'), findsOneWidget);
      expect(find.byType(TaskDetailEditor), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    for (final size in [
      const Size(1440, 900),
      const Size(1024, 768),
      const Size(320, 740),
    ]) {
      testWidgets('approved workspace ${size.width} dark=$dark', (
        tester,
      ) async {
        final (_, key) = await pump(tester, size, dark);
        final mode = dark ? 'dark' : 'light';
        if (size.width >= 840) {
          expect(
            tester
                .getCenter(find.byKey(const ValueKey('menval-header-search')))
                .dx,
            lessThan(tester.getCenter(find.text('منوال').first).dx),
          );
          for (final section in [0, 5, 4]) {
            expect(
              find.byKey(ValueKey('desktop-nav-$section')),
              findsOneWidget,
            );
          }
          expect(find.text('جست‌وجو در کارها'), findsOneWidget);
          expect(find.byTooltip('ابزارها و پروژه‌ها'), findsOneWidget);
          expect(find.text('پروژه‌ها'), findsNothing);
        }
        expect(
          tester.getSize(find.byType(TaskTile).first).height,
          lessThanOrEqualTo(60),
        );
        await _capture(
          tester,
          key,
          'workspace-tasks-${size.width.toInt()}-$mode',
        );
        if (size.width >= 840) {
          await tester.tap(find.text('مرور طراحی منوال'));
          await tester.pumpAndSettle();
          expect(find.byType(TaskDetailEditor), findsOneWidget);
          expect(find.byType(ModalBarrier).hitTestable(), findsNothing);
          await _capture(
            tester,
            key,
            'workspace-detail-${size.width.toInt()}-$mode',
          );
          await tester.tap(find.byTooltip('بستن ویرایشگر'));
          await tester.pumpAndSettle();
          expect(find.byType(TaskDetailEditor), findsNothing);
        }
        await tester.tap(find.byTooltip('کار جدید'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('inline-task-title')),
          'مرور کارهای فردا',
        );
        await tester.pumpAndSettle();
        expect(find.byType(TaskTile), findsWidgets);
        expect(find.byType(ModalBarrier).hitTestable(), findsNothing);
        await _capture(
          tester,
          key,
          'workspace-inline-${size.width.toInt()}-$mode',
        );
        await tester.tap(find.byTooltip('بستن افزودن کار'));
        await tester.pumpAndSettle();
        for (final (label, mobileKey, file) in [
          ('عادت‌ها', 'approved-nav-4', 'habits'),
          ('تقویم', 'approved-nav-5', 'calendar'),
        ]) {
          final target = size.width < 840
              ? find.byKey(ValueKey(mobileKey))
              : find.widgetWithText(ListTile, label);
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
          await _capture(
            tester,
            key,
            'workspace-$file-${size.width.toInt()}-$mode',
          );
          expect(tester.takeException(), isNull);
        }
        expect(
          find.byType(MenvalCheckbox),
          findsNothing,
        ); // calendar has no task-completion targets
      });
    }
  }

  testWidgets(
    '320px inline capture leaves scrolling content with keyboard and large text',
    (tester) async {
      await pump(tester, const Size(320, 740), true, scale: 2);
      await tester.tap(find.byKey(const ValueKey('menval-create-fab')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      expect(find.byType(ModalBarrier).hitTestable(), findsNothing);
      expect(find.byType(TaskTile), findsWidgets);
      expect(
        tester.getRect(find.byKey(const ValueKey('inline-task-submit'))).bottom,
        lessThan(520),
      );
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
