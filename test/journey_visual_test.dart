import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/app_theme.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/features/journey/journey_screen.dart';
import 'package:menwaal/features/projects/data/project.dart';

import 'support/fake_projects_api.dart';
import 'support/fake_tasks_api.dart';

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

  for (final width in [390.0, 1024.0]) {
    testWidgets('journey screenshot at ${width.toInt()}px', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final projects = FakeProjectsApi(
        projects: [
          const Project(id: 'p', name: 'دانشگاه', color: '#2563eb'),
        ],
      );
      final tasks = FakeTasksApi()
        ..seed('p', 'مرور منابع درس', completed: true)
        ..seed('p', 'تکمیل تمرین دوم')
        ..seed('p', 'آمادگی برای امتحان')
        ..seed('p', 'دفاع پایان‌نامه');
      final settings = MemoryCalendarSettingsStore();
      await settings.write('journey.fixture.selection', 'p');
      await settings.write(
        'journey.fixture.p.goal',
        '{"destination":"فارغ‌التحصیلی","reason":"زمان بیشتر برای کار و درآمد"}',
      );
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
            home: JourneyScreen(
              projectsApi: projects,
              tasksApi: tasks,
              token: () => 'fixture',
              accountId: 'fixture',
              onLogout: () async {},
              settings: settings,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('مسیر رهایی'), findsOneWidget);
      expect(find.text('تکمیل تمرین دوم'), findsOneWidget);
      expect(tester.takeException(), isNull);

      if (Platform.environment['CI'] != 'true' &&
          Platform.environment['CAPTURE_GLASS_UI'] != '1') {
        return;
      }
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final picture = await boundary.toImage(pixelRatio: 1);
        final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
        final file = File('.impeccable/review/journey-${width.toInt()}.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        picture.dispose();
      });
    });
  }
}
