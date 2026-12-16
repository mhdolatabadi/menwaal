import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/features/journey/journey_screen.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/tasks/data/task.dart';

import 'support/fake_projects_api.dart';
import 'support/fake_tasks_api.dart';

void main() {
  test('journey route is web only and exact', () {
    expect(isJourneyPath(true, '/journey'), isTrue);
    expect(isJourneyPath(true, '/journey/'), isTrue);
    expect(isJourneyPath(false, '/journey'), isFalse);
    expect(isJourneyPath(true, '/'), isFalse);
    expect(isJourneyPath(true, '/journey-other'), isFalse);
  });

  test('parents are excluded, completed leaf steps retained', () {
    const parent = Task(id: 'p', projectId: 'a', title: 'Parent');
    final child = Task(
      id: 'c',
      projectId: 'a',
      title: 'Child',
      parentId: 'p',
      completedAt: DateTime(2026),
    );
    const leaf = Task(id: 'l', projectId: 'a', title: 'Leaf');
    expect(journeySteps([parent, child, leaf]), [child, leaf]);
  });

  testWidgets('shows real project tasks and closes and reopens them', (
    tester,
  ) async {
    final projects = FakeProjectsApi(
      projects: [
        const Project(id: 'p', name: 'دانشگاه', color: '#2563eb'),
      ],
    );
    final tasks = FakeTasksApi();
    final task = tasks.seed('p', 'تمرین');
    final settings = MemoryCalendarSettingsStore();
    await settings.write('journey.user.selection', 'p');
    await settings.write(
      'journey.user.p.goal',
      '{"destination":"فراغت","reason":"زمان آزاد"}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: JourneyScreen(
          projectsApi: projects,
          tasksApi: tasks,
          token: () => 'token',
          accountId: 'user',
          onLogout: () async {},
          settings: settings,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('تمرین'), findsOneWidget);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(tasks.all.single.id, task.id);
    expect(tasks.all.single.isCompleted, isTrue);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(tasks.all.single.isCompleted, isFalse);
  });
}
