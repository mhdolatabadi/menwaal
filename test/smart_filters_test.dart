import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/search/search_view.dart';
import 'package:menwaal/features/tasks/data/task.dart';

Task _task(
  String id, {
  String? due,
  int priority = 4,
  List<String> labels = const [],
  String project = 'a',
}) => Task.fromJson({
  'id': id,
  'project_id': project,
  'title': id,
  'priority': priority,
  'sort_order': 0,
  'label_ids': labels,
  if (due != null) 'due': {'date': due},
});

void main() {
  test('results group by date, priority, project and label in order', () {
    final today = DateTime(2026, 11, 14);
    final tasks = [
      _task('later', due: '2026-12-30', priority: 1, labels: ['l1']),
      _task('none', priority: 3, project: 'b'),
      _task('late', due: '2026-11-10', priority: 1, labels: ['l1', 'l2']),
      _task('now', due: '2026-11-14', priority: 2),
    ];
    String titles(String group) => groupTasks(
      tasks,
      group,
      today: today,
      projects: const [
        Project(id: 'a', name: 'الف', color: '#7c3aed'),
        Project(id: 'b', name: 'ب', color: '#7c3aed'),
      ],
      labelName: (id) => {'l1': 'خانه', 'l2': 'تلفن'}[id],
    ).map((g) => '${g.$1}:${g.$2.map((t) => t.id).join(',')}').join(' ');

    expect(titles('none'), 'null:later,none,late,now');
    expect(titles('date'), 'دیرشده:late امروز:now بعدتر:later بی‌تاریخ:none');
    expect(
      titles('priority'),
      'اولویت ۱:later,late اولویت ۲:now اولویت ۳:none',
    );
    expect(titles('project'), 'الف:later,late,now ب:none');
    // A task with two labels appears under each.
    expect(titles('label'), '@تلفن:late @خانه:later,late بدون برچسب:none,now');
  });
}
