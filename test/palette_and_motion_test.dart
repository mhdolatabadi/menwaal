import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/app/controls.dart';
import 'package:menwaal/app/app_theme.dart';
import 'package:menwaal/app/palette.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/tasks/data/task.dart';
import 'package:menwaal/features/tasks/presentation/project_tasks_view.dart';
import 'package:menwaal/features/tasks/presentation/task_tile.dart';

import 'support/fake_tasks_api.dart';

const _work = Project(id: 'p1', name: 'کار', color: '#2563eb');

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('stone palette', () {
    for (final brightness in Brightness.values) {
      test('text keeps 4.5:1 contrast ($brightness)', () {
        final theme = brightness == Brightness.dark
            ? MenvalTheme.dark()
            : MenvalTheme.light();
        final c = theme.colorScheme;
        for (final (name, fg) in [
          ('onSurface', c.onSurface),
          ('onSurfaceVariant', c.onSurfaceVariant),
          ('primary (today)', c.primary),
          ('tertiary (tomorrow)', c.tertiary),
          ('error (overdue)', c.error),
        ]) {
          expect(
            _contrast(fg, c.surface),
            greaterThanOrEqualTo(4.5),
            reason: '$name on surface',
          );
        }
        expect(_contrast(c.onPrimary, c.primary), greaterThanOrEqualTo(4.5));
      });
    }

    test('the theme reads the stone palette', () {
      final theme = MenvalTheme.light();
      expect(theme.colorScheme.primary, const Color(0xFF5A564E));
      expect(theme.colorScheme.surface, const Color(0xFFF1EDE9));
      expect(MenvalTheme.dark().colorScheme.primary, const Color(0xFFDCDDDC));
      expect(MenvalTheme.dark().colorScheme.surface, const Color(0xFF2B2C2D));
      expect(theme.colorScheme.error, MenvalPalette.stone.light.overdue);
      expect(
        theme.extension<MenvalPaletteColors>()!.colors,
        MenvalPalette.stone.light,
      );
    });

    for (final brightness in Brightness.values) {
      test('text reads on sheets and selection ($brightness)', () {
        final theme = brightness == Brightness.dark
            ? MenvalTheme.dark()
            : MenvalTheme.light();
        final c = theme.colorScheme;
        for (final sheet in [c.surfaceContainerLow, c.surfaceContainer]) {
          expect(_contrast(c.onSurface, sheet), greaterThanOrEqualTo(4.5));
          expect(
            _contrast(c.onSurfaceVariant, sheet),
            greaterThanOrEqualTo(4.5),
          );
        }
        expect(
          _contrast(c.onPrimaryContainer, c.primaryContainer),
          greaterThanOrEqualTo(4.5),
        );
        // Priority marks are not text; 3:1 keeps them visible.
        for (final mark in MenvalPalette.stone.of(brightness).priorities) {
          expect(_contrast(mark, c.surface), greaterThanOrEqualTo(3));
        }
      });
    }

    for (final brightness in Brightness.values) {
      testWidgets('rendered tomorrow pill keeps contrast ($brightness)', (
        tester,
      ) async {
        final theme = brightness == Brightness.dark
            ? MenvalTheme.dark()
            : MenvalTheme.light();
        final task = FakeTasksApi().seed(
          'p1',
          'کار فردا',
          dates: TaskDates(
            due: TaskDue.onDay(DateTime.now().add(const Duration(days: 1))),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: TaskTile(task: task, onToggle: () {}, onOpen: () {}),
            ),
          ),
        );
        final label = find.text('فردا');
        final ink = tester.widget<Text>(label).style!.color!;
        final box = tester.widget<DecoratedBox>(
          find.ancestor(of: label, matching: find.byType(DecoratedBox)).first,
        );
        final fill = (box.decoration as BoxDecoration).color!;
        expect(
          _contrast(ink, Color.alphaBlend(fill, theme.colorScheme.surface)),
          greaterThanOrEqualTo(4.5),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  for (final palette in MenvalPalette.choices.skip(1)) {
    for (final brightness in Brightness.values) {
      test('${palette.name} maintains readable controls in $brightness', () {
        final colors = palette.of(brightness);
        for (final surface in [
          colors.surface,
          colors.softGround,
          colors.primaryContainer,
        ]) {
          for (final ink in [
            colors.onSurface,
            colors.onSurfaceVariant,
            colors.accent,
            colors.overdue,
          ]) {
            expect(_contrast(ink, surface), greaterThanOrEqualTo(4.5));
          }
        }
        expect(
          _contrast(colors.primary, colors.onPrimary),
          greaterThanOrEqualTo(4.5),
        );
      });
    }
  }

  group('motion', () {
    late FakeTasksApi api;
    setUp(() => api = FakeTasksApi());

    Future<void> pumpView(WidgetTester tester, {bool reduced = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: ProjectTasksView(
                  project: _work,
                  api: api,
                  token: () => 'token',
                  moveTargets: () => const [_work],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a completed row shows its check, then folds away', (
      tester,
    ) async {
      api.seed('p1', 'نوشتن گزارش');
      await pumpView(tester);

      await tester.tap(find.bySemanticsLabel('انجام «نوشتن گزارش»'));
      await tester.pump(const Duration(milliseconds: 80));
      // Still on screen and checked while it lingers; not yet sent.
      expect(find.text('نوشتن گزارش'), findsOneWidget);
      expect(
        tester.widget<MenvalCheckbox>(find.byType(MenvalCheckbox)).value,
        isTrue,
      );
      expect(api.byTitle('نوشتن گزارش').isCompleted, isFalse);

      await tester.pumpAndSettle();
      expect(find.text('نوشتن گزارش'), findsNothing);
      expect(api.byTitle('نوشتن گزارش').isCompleted, isTrue);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('with reduced motion the row goes at once', (tester) async {
      api.seed('p1', 'نوشتن گزارش');
      await pumpView(tester, reduced: true);

      await tester.tap(find.bySemanticsLabel('انجام «نوشتن گزارش»'));
      await tester.pump();
      expect(api.byTitle('نوشتن گزارش').isCompleted, isTrue);
      await tester.pump();
      expect(find.text('نوشتن گزارش'), findsNothing);
    });

    testWidgets('a new task grows into the list', (tester) async {
      await pumpView(tester);
      await tester.enterText(find.byType(TextField), 'تازه');
      await tester.pump();
      await tester.tap(find.byTooltip('افزودن کار'));
      // The row appears, starts growing on the next frame, and is midway
      // a little later.
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // The row starts at no height, so look offstage too.
      SizeTransition growth() => tester.widget<SizeTransition>(
        find
            .ancestor(
              of: find.text('تازه', skipOffstage: false),
              matching: find.byType(SizeTransition, skipOffstage: false),
            )
            .first,
      );
      expect(growth().sizeFactor.value, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(growth().sizeFactor.value, 1);
    });
  });
}
