import 'package:flutter/gestures.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/app_theme.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/features/habits/habit.dart';
import 'package:menwaal/features/habits/habit_detail.dart';
import 'package:menwaal/features/habits/habit_editor.dart';
import 'package:menwaal/features/habits/habits_controller.dart';
import 'package:menwaal/features/habits/habits_view.dart';

import 'package:menwaal/features/home/home_screen.dart';
import 'package:menwaal/features/projects/application/projects_controller.dart';
import 'package:menwaal/features/projects/data/project.dart';

import 'support/fake_habits_api.dart';
import 'support/fake_projects_api.dart';
import 'support/fake_tasks_api.dart';

class _ShellApi extends FakeTasksApi implements HabitsApi {
  final habits = seeded();

  @override
  Future<Map<String, dynamic>> habitRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => habits.habitRequest(token, method, path, body: body);
}

final now = DateTime(2026, 10, 22, 12);
final today = epochDay(now);
String key(int offset) => dayKey(today - offset);

/// The calm light design the app is moving to, for review captures only.
final calm = ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF0E7490),
    primary: const Color(0xFF0E7490),
    surface: Colors.white,
    outlineVariant: const Color(0xFFEEF0F2),
  ),
  fontFamily: 'Vazirmatn',
);

FakeHabitsApi seeded() {
  final api = FakeHabitsApi();
  api.seed(
    'ورزش صبحگاهی',
    color: 0,
    entries: {
      for (final o in [0, 1, 3, 4, 5, 6, 8, 9, 10, 12, 13, 15, 20]) key(o): 1,
      key(2): 0,
    },
  );
  api.seed(
    'مطالعهٔ ۳۰ دقیقه',
    color: 8,
    num: 3,
    den: 7,
    entries: {
      for (final o in [1, 3, 6, 9, 11, 13]) key(o): 1,
    },
  );
  api.seed(
    'آب خوردن',
    color: 11,
    kind: 'numeric',
    target: 8,
    unit: 'لیوان',
    entries: {key(0): 6, key(1): 8, key(2): 8, key(3): 5, key(4): 7},
  );
  api.seed('بدون شبکهٔ اجتماعی بعد از ساعت ده شب و پیش از خواب', color: 13);
  return api;
}

Future<HabitsController> pump(
  WidgetTester tester,
  FakeHabitsApi api, {
  Size size = const Size(390, 844),
  ThemeData? theme,
  double textScale = 1,
  GlobalKey? captureKey,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = HabitsController(api: api, token: () => 't', now: now);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('fa'),
        supportedLocales: const [Locale('fa')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: theme ?? MenvalTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(body: HabitsView(controller: controller)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  setUpAll(() async {
    final font = FontLoader('Vazirmatn')
      ..addFont(rootBundle.load('assets/fonts/Vazirmatn-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Vazirmatn-Bold.ttf'));
    await font.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  testWidgets('lists habits with today first and toggles a day', (
    tester,
  ) async {
    final api = seeded();
    final controller = await pump(tester, api);
    expect(find.text('ورزش صبحگاهی'), findsOneWidget);
    expect(find.text('آب خوردن'), findsOneWidget);
    // Today's cell sits next to the name; the numeric habit shows amounts.
    expect(find.bySemanticsLabel('آب خوردن، امروز: ۶ لیوان'), findsOneWidget);

    final today = find.bySemanticsLabel(
      'مطالعهٔ ۳۰ دقیقه، امروز: در بازهٔ انجام‌شده',
    );
    expect(today, findsOneWidget);
    await tester.tap(today);
    await tester.pumpAndSettle();
    expect(api.calls.last.$1, 'PUT');
    expect(api.calls.last.$2, endsWith('/entries/${key(0)}'));
    expect(api.calls.last.$3, {'value': 1.0, 'skip': false});
    final habit = controller.all[1];
    expect(habit.entries[epochDay(now)]?.value, 1);
    final inset = find.byKey(ValueKey('habit-today-inset-${habit.id}'));
    final raised = find.byKey(ValueKey('habit-today-raised-${habit.id}'));
    expect(inset, findsOneWidget);
    expect(raised, findsNothing);

    // done → not done → skipped → unknown.
    for (final expected in ['انجام نشد', 'رد شد', 'در بازهٔ انجام‌شده']) {
      await tester.tap(
        find.bySemanticsLabel(RegExp('^مطالعهٔ ۳۰ دقیقه، امروز')),
      );
      await tester.pumpAndSettle();
      if (expected == 'انجام نشد') {
        expect(raised, findsOneWidget);
        expect(inset, findsNothing);
      }

      expect(
        find.bySemanticsLabel('مطالعهٔ ۳۰ دقیقه، امروز: $expected'),
        findsOneWidget,
      );
    }
    expect(api.calls.last.$1, 'DELETE');
  });

  testWidgets(
    'scrolling history keeps check-ins attached to their actual dates',
    (tester) async {
      final api = seeded();
      final controller = await pump(tester, api);
      final habit = controller.all.last;
      final pastDay = today - 20;
      Finder cellFor(int day) => find.byWidgetPredicate(
        (widget) =>
            widget is CheckCell &&
            widget.habit.id == habit.id &&
            widget.day == day,
      );
      expect(find.byKey(const ValueKey('habit-history-range')), findsNothing);
      expect(find.byTooltip('نمایش ۷ روز'), findsNothing);
      expect(find.byTooltip('نمایش ۱۴ روز'), findsNothing);
      expect(find.byTooltip('نمایش ۳۰ روز'), findsNothing);
      final history = tester.widget<ListView>(
        find.byKey(ValueKey('habit-history-${habit.id}')),
      );
      expect(history.childrenDelegate.estimatedChildCount, 29);
      final scroll = history.controller!;
      scroll.jumpTo((today - pastDay - 1) * habitCellWidth);
      await tester.pumpAndSettle();
      await tester.tap(cellFor(pastDay));
      await tester.pumpAndSettle();
      expect(api.calls.last.$2, endsWith('/entries/${dayKey(pastDay)}'));
      expect(controller.byId(habit.id)!.entries[pastDay]?.value, 1);

      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      scroll.jumpTo((today - pastDay - 1) * habitCellWidth);
      await tester.pumpAndSettle();
      final cell = tester.widget<CheckCell>(cellFor(pastDay));
      expect(cell.stats.counts(pastDay), isTrue);
      expect(controller.byId(habit.id)!.entries[pastDay]?.value, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('history scrolls together while names remain visible at 320px', (
    tester,
  ) async {
    final controller = await pump(tester, seeded(), size: const Size(320, 700));
    final name = find.text('ورزش صبحگاهی');
    final nameBounds = tester.getRect(name);
    final todayCell = find.byKey(
      ValueKey('${controller.all.first.id}-${dayKey(today)}'),
    );
    final todayBounds = tester.getRect(todayCell);
    expect(todayBounds.size, const Size(48, 48));
    final nextToday = find.byKey(
      ValueKey('${controller.all[1].id}-${dayKey(today)}'),
    );
    expect(tester.getRect(nextToday).top - todayBounds.bottom, 4);
    expect(find.widgetWithText(TextButton, 'امروز'), findsNothing);
    final history = find.byKey(
      ValueKey('habit-history-${controller.all.first.id}'),
    );
    await tester.drag(history, const Offset(160, 0));
    await tester.pumpAndSettle();
    final offset = tester.widget<ListView>(history).controller!.offset;
    expect(offset, greaterThan(0));
    final header = tester.widget<ListView>(
      find.byKey(const ValueKey('habit-history-header')),
    );
    expect(header.controller!.offset, closeTo(offset, 0.1));
    for (final habit in controller.all) {
      final row = tester.widget<ListView>(
        find.byKey(ValueKey('habit-history-${habit.id}')),
      );
      expect(row.controller!.offset, closeTo(offset, 0.1));
    }
    expect(tester.getRect(name), nameBounds);
    expect(tester.getRect(todayCell), todayBounds);
    expect(todayCell.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('remounted history rows follow the current date offset', (
    tester,
  ) async {
    final api = seeded();
    for (var index = 0; index < 36; index++) {
      api.seed('عادت نمونه $index');
    }
    final controller = await pump(tester, api, size: const Size(320, 700));
    final first = find.byKey(
      ValueKey('habit-history-${controller.all.first.id}'),
    );
    final later = find.byKey(
      ValueKey('habit-history-${controller.all[24].id}'),
    );
    final vertical = find
        .byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        )
        .first;
    double offset(Finder lane) =>
        tester.widget<ListView>(lane).controller!.offset;

    await tester.drag(first, const Offset(100, 0));
    await tester.pumpAndSettle();
    final initial = offset(first);
    await tester.scrollUntilVisible(later, 320, scrollable: vertical);
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    expect(offset(later), closeTo(initial, .1));

    await tester.drag(later, const Offset(160, 0));
    await tester.pumpAndSettle();
    final moved = offset(later);
    expect(moved, greaterThan(initial));
    await tester.scrollUntilVisible(first, -320, scrollable: vertical);
    await tester.pumpAndSettle();
    expect(offset(first), closeTo(moved, .1));
  });

  testWidgets('scrolling updates the visible history period', (tester) async {
    final api = seeded();
    final controller = await pump(tester, api, size: const Size(320, 700));
    final history = find.byKey(
      ValueKey('habit-history-${controller.all.first.id}'),
    );
    ScrollController scroll() => tester.widget<ListView>(history).controller!;
    final originalPeriod = tester
        .widget<Text>(find.byKey(const ValueKey('habit-visible-period')))
        .data;
    await tester.drag(
      find.byKey(const ValueKey('habit-history-header')),
      const Offset(160, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(scroll().offset, greaterThan(0));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('habit-visible-period')))
          .data,
      isNot(originalPeriod),
    );
    final before = api.calls.length;
    await tester.drag(history, const Offset(-1000, 0));
    await tester.pumpAndSettle();
    expect(scroll().offset, 0);
    expect(find.byTooltip('روزهای جدیدتر'), findsNothing);
    expect(find.byTooltip('روزهای قدیمی‌تر'), findsNothing);
    expect(api.calls.length, before);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact well wraps its content and fixes streaks opposite names',
    (tester) async {
      final controller = await pump(
        tester,
        seeded(),
        size: const Size(1100, 900),
      );
      final well = tester.renderObject<RenderSliver>(
        find.byKey(const ValueKey('habit-history-well')),
      );
      expect(well.geometry!.scrollExtent, lessThan(400));
      final habit = controller.all.first;
      final row = find.byWidgetPredicate(
        (widget) => widget is HabitRow && widget.habit.id == habit.id,
      );
      expect(tester.getSize(row).height, 52);
      final streak = tester.getRect(
        find.byKey(ValueKey('habit-streak-${habit.id}')),
      );
      final history = tester.getRect(
        find.byKey(ValueKey('habit-history-${habit.id}')),
      );
      final name = tester.getRect(find.text(habit.name));
      expect(streak.right, lessThanOrEqualTo(history.left));
      expect(history.right, lessThanOrEqualTo(name.left));
      expect(streak.center.dy, closeTo(name.center.dy, 1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the shell offers habits as a destination', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final projects = ProjectsController(
      api: FakeProjectsApi(
        projects: const [
          Project(
            id: 'inbox',
            name: 'صندوق ورودی',
            isInbox: true,
            color: '#0F8B7C',
          ),
        ],
      ),
      token: () => 't',
    );
    addTearDown(projects.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fa'),
        supportedLocales: const [Locale('fa')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: MenvalTheme.light(),
        home: HomeScreen(
          email: 'demo@example.com',
          projects: projects,
          tasksApi: _ShellApi(),
          token: () => 't',
          onLogout: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('approved-nav-4')));
    await tester.pumpAndSettle();
    expect(find.byType(HabitsView), findsOneWidget);
    expect(find.byKey(const ValueKey('habit-history-range')), findsNothing);
    expect(find.byTooltip('نمایش و ترتیب'), findsOneWidget);
    expect(find.text('ورزش صبحگاهی'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a refused check-in rolls back with a message', (tester) async {
    final api = seeded();
    await pump(tester, api);
    api.failNext = const ApiException('اتصال به سرور برقرار نشد.');
    await tester.tap(find.bySemanticsLabel('ورزش صبحگاهی، امروز: انجام شد'));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel('ورزش صبحگاهی، امروز: انجام شد'),
      findsOneWidget,
    );
    expect(find.textContaining('ثبت نشد'), findsOneWidget);
  });

  testWidgets('measurable habits take an amount', (tester) async {
    final api = seeded();
    await pump(tester, api);
    await tester.tap(find.bySemanticsLabel('آب خوردن، امروز: ۶ لیوان'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '۷٫۵');
    await tester.tap(find.text('ثبت'));
    await tester.pumpAndSettle();
    expect(api.calls.last.$3, {'value': 7.5, 'skip': false});
    expect(find.text('۷٫۵'), findsOneWidget);
  });

  testWidgets('creates a yes/no habit through Loop\'s flow', (tester) async {
    final api = FakeHabitsApi();
    await pump(tester, api);
    expect(find.text('هنوز عادتی نساخته‌اید.'), findsOneWidget);
    await tester.tap(find.text('عادت تازه'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بله یا نه'));
    await tester.pumpAndSettle();
    expect(find.byType(HabitEditor), findsOneWidget);
    await tester.tap(find.text('ذخیره'));
    await tester.pumpAndSettle();
    expect(find.text('نام عادت را بنویسید.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'مدیتیشن');
    await tester.tap(find.text('هر روز'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('۲ بار در هفته').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ذخیره'));
    await tester.pumpAndSettle();
    expect(api.calls.last.$3, containsPair('freq_num', 2));
    expect(api.calls.last.$3, containsPair('freq_den', 7));
    expect(api.calls.last.$3, containsPair('kind', 'boolean'));
    expect(find.byType(HabitEditor), findsNothing);
    expect(find.text('مدیتیشن'), findsOneWidget);
  });

  testWidgets('detail shows every Loop section and archives', (tester) async {
    final api = seeded();
    await pump(tester, api);
    await tester.tap(find.text('ورزش صبحگاهی'));
    await tester.pumpAndSettle();
    expect(find.byType(HabitDetailScreen), findsOneWidget);
    for (final title in [
      'نمای کلی',
      'قدرت عادت',
      'تاریخچه',
      'تقویم',
      'بهترین زنجیره‌ها',
      'تکرار',
    ]) {
      await tester.scrollUntilVisible(
        find.text(title),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(title), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('بیشتر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بایگانی'));
    await tester.pumpAndSettle();
    expect(api.calls.last.$3, {'archived': true});
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('ورزش صبحگاهی'), findsNothing);
  });

  for (final layout in [
    ('habits-phone', const Size(390, 844), false, 1.0),
    ('habits-narrow-dark-large', const Size(320, 700), true, 1.6),
    ('habits-desktop', const Size(1280, 800), false, 1.0),
  ]) {
    testWidgets('layout: ${layout.$1}', (tester) async {
      final captureKey = GlobalKey();
      final api = seeded();
      await pump(
        tester,
        api,
        size: layout.$2,
        theme: layout.$3 ? MenvalTheme.dark() : MenvalTheme.light(),
        textScale: layout.$4,
        captureKey: captureKey,
      );
      expect(tester.takeException(), isNull);
      // Date history scrolls independently; every day retains a 48px target.
      final cell = tester.getSize(find.byType(CheckCell).first);
      expect(cell.width, greaterThanOrEqualTo(48));
      expect(cell.height, greaterThanOrEqualTo(48));
      // The add button never covers the last habit.
      final last = find.textContaining('بدون شبکهٔ اجتماعی');
      await tester.scrollUntilVisible(
        last,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      final fab = tester.getRect(find.byType(FloatingActionButton));
      final row = tester.getRect(
        find.ancestor(of: last, matching: find.byType(HabitRow)),
      );
      expect(row.bottom <= fab.top || !row.overlaps(fab), isTrue);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 800));
      await tester.pumpAndSettle();
      await _capture(tester, captureKey, layout.$1);
      await tester.tap(find.text('ورزش صبحگاهی'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _capture(tester, captureKey, '${layout.$1}-detail');
      await tester.scrollUntilVisible(
        find.text('تقویم'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _capture(tester, captureKey, '${layout.$1}-detail-2');
    });
  }

  testWidgets('review capture in the calm design', (tester) async {
    final captureKey = GlobalKey();
    await pump(tester, seeded(), theme: calm, captureKey: captureKey);
    await _capture(tester, captureKey, 'habits-calm');
    await tester.tap(find.text('آب خوردن'));
    await tester.pumpAndSettle();
    await _capture(tester, captureKey, 'habits-calm-detail');
    expect(tester.takeException(), isNull);
  });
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
