// Offline native review fixture; no account or production data.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:menwaal/app/app_theme.dart';
import 'package:menwaal/core/settings/theme_preferences.dart';
import 'package:menwaal/features/home/home_screen.dart';
import 'package:menwaal/features/habits/habits_controller.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:menwaal/features/calendar_connections/calendar_connections.dart';
import 'package:menwaal/features/projects/application/projects_controller.dart';
import 'package:menwaal/features/projects/data/project.dart';

import '../test/support/fake_projects_api.dart';
import '../test/support/fake_scrum_api.dart';
import '../test/support/fake_habits_api.dart';

import 'navigation_perf.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SemanticsBinding.instance.ensureSemantics();
  final api = _CalendarPreviewApi();
  final appearance = ThemePreferences();
  final projects = ProjectsController(
    api: FakeProjectsApi(
      projects: [
        const Project(
          id: 'inbox',
          name: 'صندوق ورودی',
          color: '#2563eb',
          isInbox: true,
        ),
        const Project(id: 'personal', name: 'پروژهٔ شخصی', color: '#98503D'),
      ],
    ),
    token: () => 'preview',
  );
  runApp(
    ListenableBuilder(
      listenable: appearance,
      builder: (context, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('fa'),
        supportedLocales: const [Locale('fa')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: MenvalTheme.light(),
        darkTheme: MenvalTheme.dark(),
        themeMode: appearance.mode,
        builder: (context, child) => ThemePreferencesScope(
          preferences: appearance,
          child: ReviewNavigationTiming(child: child!),
        ),
        home: HomeScreen(
          email: 'preview@example.com',
          onLogout: () {},
          projects: projects,
          tasksApi: api,
          token: () => 'preview',
        ),
      ),
    ),
  );
}

// Synthetic Google-shaped data only; the fixture never starts real consent.
class _CalendarPreviewApi extends FakeScrumApi
    implements CalendarConnectionsApi, HabitsApi {
  final _habits = FakeHabitsApi();

  _CalendarPreviewApi() {
    final now = DateTime.now();
    String day(int offset) => DateTime(
      now.year,
      now.month,
      now.day - offset,
    ).toIso8601String().substring(0, 10);
    _habits.seed('مطالعهٔ روزانه', entries: {day(0): 1, day(1): 1, day(3): 1});
    _habits.seed('پیاده‌روی', entries: {day(1): 1, day(2): 1});
    _habits.seed('نوشتن', entries: {day(0): 1, day(2): 1, day(4): 1});
    if (const bool.fromEnvironment('REVIEW_DENSE')) {
      for (var index = 0; index < 32; index++) {
        _habits.seed(
          'عادت نمونهٔ ${index + 1}',
          entries: {
            for (var offset = 0; offset < 90; offset++)
              if ((offset + index) % 4 != 0) day(offset): 1,
          },
        );
      }
      for (var index = 0; index < 80; index++) {
        seed('inbox', 'کار نمونهٔ ${index + 1}');
      }
    }
    for (var offset = 0; offset < 3; offset++) {
      seed(
        'inbox',
        'مرور برنامه ${offset + 1}',
        dates: TaskDates(
          due: TaskDue.at(
            DateTime(now.year, now.month, now.day + offset, 10 + offset),
            'Asia/Tehran',
          ),
          durationMinutes: 60,
        ),
      );
    }
  }

  @override
  Future<Map<String, dynamic>> habitRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => _habits.habitRequest(token, method, path, body: body);

  @override
  Future<Map<String, dynamic>> calendarRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    if (path.endsWith('/calendars')) {
      return {
        'version': 1,
        'calendars': [
          {
            'id': 'preview-calendar',
            'title': 'مطالعه و جلسه‌ها',
            'time_zone': 'Asia/Tehran',
            'selected': true,
          },
        ],
      };
    }
    if (Uri.parse(path).path.endsWith('/events')) {
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final tomorrow = DateTime.now()
          .add(const Duration(days: 1))
          .toIso8601String()
          .substring(0, 10);
      return {
        'complete': true,
        'events': [
          {
            'id': 'preview-event',
            'calendar_id': 'preview-calendar',
            'title': 'جلسهٔ مطالعه',
            'start': {'date': day},
            'end': {'date': tomorrow},
            'read_only': true,
          },
        ],
      };
    }
    return {
      'configured': true,
      'connections': [
        {
          'id': 'preview-connection',
          'provider': 'google',
          'status': 'connected',
          'version': 1,
        },
      ],
    };
  }
}
