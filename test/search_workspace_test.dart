import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/app_theme.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/search/search.dart';
import 'package:menwaal/features/search/search_view.dart';
import 'package:menwaal/features/tasks/presentation/task_detail_sheet.dart';
import 'package:menwaal/features/labels/application/labels_controller.dart';

import 'support/fake_tasks_api.dart';
import 'support/fake_sections_api.dart';
import 'support/fake_labels_api.dart';

class SearchFixture extends FakeTasksApi implements SearchApi {
  final requests = <Uri>[];
  bool fail = false;
  bool hasMore = false;
  final filters = <Map<String, dynamic>>[];
  List<Map<String, dynamic>>? searchTasks;
  @override
  Future<Map<String, dynamic>> searchRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final uri = Uri.parse(path);
    requests.add(uri);
    if (fail) throw const ApiException('invalid', statusCode: 400);
    if (uri.path == '/api/v1/search') {
      return {
        'tasks':
            searchTasks ??
            [
              {
                'id': 'read',
                'project_id': 'work',
                'title': 'مطالعهٔ کتاب طراحی سیستم',
                'description': 'یادداشت‌ها',
                'priority': 2,
                'sort_order': 0,
              },
            ],
        'has_more': hasMore,
      };
    }
    if (method == 'POST') {
      final saved = {'id': 'saved${filters.length}', ...body!};
      filters.add(saved);
      return {'filter': saved};
    }
    if (method == 'PUT') {
      final id = uri.pathSegments.last;
      final saved = {'id': id, ...body!};
      filters[filters.indexWhere((f) => f['id'] == id)] = saved;
      return {'filter': saved};
    }
    if (method == 'DELETE') filters.clear();
    return {'filters': filters};
  }
}

void main() {
  setUpAll(() async {
    for (final font in [
      ('Vazirmatn', 'assets/fonts/Vazirmatn-Regular.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(font.$1)..addFont(rootBundle.load(font.$2))).load();
    }
  });
  for (final variant in [
    ('phone', const Size(390, 844), false, 1.0),
    ('dark', const Size(390, 844), true, 1.0),
    ('large-text', const Size(320, 760), true, 2.0),
    ('wide', const Size(1440, 900), false, 1.0),
  ]) {
    testWidgets('search query and accessible layout ${variant.$1}', (
      tester,
    ) async {
      tester.view.physicalSize = variant.$2;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = SearchFixture();
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('fa'),
            supportedLocales: const [Locale('fa')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: variant.$3 ? MenvalTheme.dark() : MenvalTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(variant.$4),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: SearchWorkspace(
              api: api,
              tasks: api,
              token: () => 'token',
              projects: () => const [
                Project(id: 'work', name: 'کار', color: '#98503D'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField).first, 'امروز & p1');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(api.requests.last.queryParameters['q'], 'امروز & p1');
      expect(
        api.requests.last.queryParameters['today'],
        matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
      );
      expect(tester.takeException(), isNull);
      if (Platform.environment['CAPTURE_GLASS_UI'] == '1') {
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('.impeccable/review/search-${variant.$1}.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
      api.fail = true;
      final requestsBeforeFailure = api.requests.length;
      // Submitting a search dismisses the keyboard. Reconnect the input before
      // sending another IME action, as a user editing and submitting would.
      await tester.showKeyboard(find.byType(TextField).first);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(api.requests.length, requestsBeforeFailure + 1);
      // At large text sizes this lazy ListView has not built the error yet.
      // Select its scrollable explicitly: the text field also owns one.
      await tester.scrollUntilVisible(
        find.textContaining('عبارت فیلتر معتبر نیست'),
        160,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.textContaining('عبارت فیلتر معتبر نیست'), findsOneWidget);
      await tester.ensureVisible(find.text('تلاش دوباره'));
      api.fail = false;
      await tester.tap(find.text('تلاش دوباره'));
      await tester.pumpAndSettle();
      expect(api.requests.length, requestsBeforeFailure + 2);
      expect(find.textContaining('عبارت فیلتر معتبر نیست'), findsNothing);
      expect(find.text('مطالعهٔ کتاب طراحی سیستم'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('saved filter persists confirmed query and reloads selection', (
    tester,
  ) async {
    final api = SearchFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: SearchWorkspace(
          api: api,
          tasks: api,
          token: () => 'token',
          projects: () => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'p1');
    await tester.tap(find.text('ذخیرهٔ فیلتر'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'نام فیلتر'),
      'مهم‌ها',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'ذخیره'));
    await tester.pumpAndSettle();
    expect(api.filters.single['query'], 'p1');
    expect(api.filters.single['group_by'], 'none');
    // The saved filter is applied: its name heads the page.
    expect(find.widgetWithText(AppBar, 'مهم‌ها'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'other');
    await tester.tap(find.widgetWithText(InputChip, 'مهم‌ها'));
    await tester.pumpAndSettle();
    expect(
      api.requests
          .lastWhere((r) => r.path == '/api/v1/search')
          .queryParameters['q'],
      'p1',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'search detail loads sections, children and shared label picker',
    (tester) async {
      tester.view.physicalSize = const Size(600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = SearchFixture();
      final sections = FakeSectionsApi(tasks: api);
      final section = sections.seed('work', 'Reading section');
      final parent = api.seed(
        'work',
        'Parent from search',
        sectionId: section.id,
      );
      api.seed('work', 'Existing child', parent: parent);
      api.searchTasks = [
        {
          'id': parent.id,
          'project_id': 'work',
          'section_id': section.id,
          'title': parent.title,
          'priority': 4,
          'sort_order': 0,
          'subtask_count': 1,
        },
      ];
      final labels = LabelsController(
        api: FakeLabelsApi(tasks: api)..seed('Reading'),
        token: () => 'token',
      );
      addTearDown(labels.dispose);
      await labels.load();
      await tester.pumpWidget(
        MaterialApp(
          home: SearchWorkspace(
            api: api,
            tasks: api,
            sections: sections,
            labels: labels,
            token: () => 'token',
            projects: () => const [
              Project(id: 'work', name: 'Work', color: '#98503D'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Parent from search'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskDetailEditor), findsOneWidget);
      expect(find.text('Reading section'), findsOneWidget);
      expect(find.text('Existing child'), findsOneWidget);
      expect(find.text('برچسب‌ها'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed project load does not open an incomplete task editor', (
    tester,
  ) async {
    final api = SearchFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: SearchWorkspace(
          api: api,
          tasks: api,
          token: () => 'token',
          projects: () => const [
            Project(id: 'work', name: 'Work', color: '#98503D'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    api.failNext = const ApiException('offline');
    await tester.tap(find.text('مطالعهٔ کتاب طراحی سیستم'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskDetailEditor), findsNothing);
    expect(
      find.text('جزئیات کار دریافت نشد؛ دوباره تلاش کنید.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
