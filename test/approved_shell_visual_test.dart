import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/app_theme.dart';
import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/core/settings/start_view.dart';
import 'package:menwaal/core/settings/theme_preferences.dart';
import 'package:menwaal/features/calendar/calendar_events_controller.dart';
import 'package:menwaal/features/search/search.dart';
import 'package:menwaal/features/habits/habit.dart';
import 'package:menwaal/features/habits/habits_controller.dart';
import 'package:menwaal/features/home/home_screen.dart';
import 'package:menwaal/features/projects/application/projects_controller.dart';
import 'package:menwaal/features/tasks/data/task.dart';

import 'support/fake_calendar_events_api.dart';
import 'support/fake_habits_api.dart';
import 'support/fake_projects_api.dart';
import 'support/fake_tasks_api.dart';

class _ApprovedPreviewApi extends FakeTasksApi
    implements CalendarEventsApi, HabitsApi, SearchApi {
  final _events = FakeCalendarEventsApi();

  @override
  Future<Map<String, dynamic>> eventRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => _events.eventRequest(token, method, path, body: body);
  @override
  Future<Map<String, dynamic>> searchRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async => {
    'tasks': <Map<String, dynamic>>[],
    'filters': <Map<String, dynamic>>[],
    'has_more': false,
  };

  final _habits = FakeHabitsApi();

  @override
  Future<Map<String, dynamic>> habitRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => _habits.habitRequest(token, method, path, body: body);

  void seedFixture() {
    final today = DateTime.now();
    DateTime at(int hour, int minute, {int delta = 0}) =>
        DateTime(today.year, today.month, today.day + delta, hour, minute);

    seed(
      'inbox',
      'مرور طراحی منوال',
      dates: TaskDates(
        due: TaskDue.at(at(9, 30), 'Asia/Tehran'),
        durationMinutes: 60,
      ),
    );
    seed(
      'inbox',
      'آماده‌سازی گزارش پروژه',
      dates: TaskDates(
        due: TaskDue.at(at(11, 0), 'Asia/Tehran'),
        durationMinutes: 90,
      ),
    );
    seed(
      'inbox',
      'مطالعه DDIA',
      dates: TaskDates(
        due: TaskDue.at(at(20, 0), 'Asia/Tehran'),
        durationMinutes: 45,
      ),
    );
    seed(
      'inbox',
      'پاسخ به پیام‌ها',
      dates: TaskDates(due: TaskDue.onDay(at(0, 0))),
    );
    seed(
      'inbox',
      'مرور کارهای فردا',
      dates: TaskDates(due: TaskDue.onDay(at(0, 0))),
    );

    // Other weekdays have simultaneous events, as in the approved time grid.
    seed(
      'inbox',
      'کلاس',
      dates: TaskDates(
        due: TaskDue.at(at(13, 0, delta: 1), 'Asia/Tehran'),
        durationMinutes: 60,
      ),
    );
    seed(
      'inbox',
      'ورزش',
      dates: TaskDates(
        due: TaskDue.at(at(15, 0, delta: 2), 'Asia/Tehran'),
        durationMinutes: 70,
      ),
    );
    seed(
      'inbox',
      'جلسه',
      dates: TaskDates(
        due: TaskDue.at(at(10, 0, delta: -1), 'Asia/Tehran'),
        durationMinutes: 60,
      ),
    );

    final todayDay = epochDay(today);
    Map<String, double> checked(List<int> offsets) => {
      for (final delta in offsets) dayKey(todayDay - delta): 1,
    };
    _habits.seed('مطالعه', entries: checked([0, 1, 3, 4]));
    _habits.seed('ورزش', entries: checked([1, 3]));
    _habits.seed('نوشتن', entries: checked([0, 2, 4]));
    _habits.seed('پیاده‌روی', entries: checked([0, 1, 2, 3]));
  }
}

void main() {
  setUpAll(() async {
    final fonts = FontLoader('Vazirmatn')
      ..addFont(rootBundle.load('assets/fonts/Vazirmatn-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Vazirmatn-Bold.ttf'));
    await fonts.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  testWidgets(
    'approved three-screen shell renders with no extra input or titles',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _ApprovedPreviewApi()..seedFixture();
      final projects = ProjectsController(
        api: FakeProjectsApi(),
        token: () => 'fixture',
      );
      addTearDown(projects.dispose);
      final key = GlobalKey();

      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('fa'),
            supportedLocales: const [Locale('fa')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: MenvalTheme.light(),
            builder: (context, child) =>
                CalendarScope(settings: CalendarSettings(), child: child!),
            home: HomeScreen(
              email: 'fixture@example.com',
              onLogout: () {},
              projects: projects,
              tasksApi: api,
              token: () => 'fixture',
              startView: StartView(value: StartView.today),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('menval-wordmark')), findsOneWidget);
      expect(find.byKey(const ValueKey('menval-create-fab')), findsOneWidget);
      expect(find.byKey(const ValueKey('inline-task-title')), findsNothing);
      expect(find.byKey(const ValueKey('approved-nav-0')), findsOneWidget);
      expect(find.text('مرور طراحی منوال'), findsOneWidget);
      await _capture(tester, key, 'approved-reference-tasks');

      await tester.tap(find.byKey(const ValueKey('approved-nav-4')));
      await tester.pumpAndSettle();
      expect(find.text('مطالعه'), findsOneWidget);
      expect(find.byKey(const ValueKey('menval-create-fab')), findsOneWidget);
      await _capture(tester, key, 'approved-reference-habits');

      await tester.tap(find.byKey(const ValueKey('approved-nav-5')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('menval-create-fab')), findsOneWidget);
      expect(find.byKey(const ValueKey('inline-task-title')), findsNothing);
      expect(
        tester
            .widget<FloatingActionButton>(
              find.byKey(const ValueKey('menval-create-fab')),
            )
            .onPressed,
        isNotNull,
      );
      await _capture(tester, key, 'approved-reference-week');
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [1024.0, 1440.0]) {
    for (final dark in [false, true]) {
      final variant = '${width.toInt()}-${dark ? 'dark' : 'light'}';
      testWidgets('desktop shell RTL layout and captures $variant', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final api = _ApprovedPreviewApi()..seedFixture();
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
          ThemePreferencesScope(
            preferences: preferences,
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: const Locale('fa'),
                supportedLocales: const [Locale('fa')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: dark ? MenvalTheme.dark() : MenvalTheme.light(),
                builder: (context, child) =>
                    CalendarScope(settings: CalendarSettings(), child: child!),
                home: HomeScreen(
                  email: 'fixture@example.com',
                  onLogout: () {},
                  projects: projects,
                  tasksApi: api,
                  token: () => 'fixture',
                  startView: StartView(value: StartView.today),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final navigation = find.byKey(const ValueKey('desktop-nav-0'));
        final search = find.byKey(const ValueKey('menval-header-search'));
        expect(navigation, findsOneWidget);
        expect(search, findsOneWidget);
        expect(
          tester.getRect(search).right,
          lessThan(tester.getRect(navigation).left),
        );
        expect(find.byKey(const ValueKey('inline-task-title')), findsNothing);
        await _capture(tester, key, 'approved-desktop-tasks-$variant');
        for (final (section, name) in [(4, 'habits'), (5, 'week')]) {
          await tester.tap(find.byKey(ValueKey('desktop-nav-$section')));
          await tester.pumpAndSettle();
          await _capture(tester, key, 'approved-desktop-$name-$variant');
          expect(tester.takeException(), isNull);
        }
      });
    }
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
