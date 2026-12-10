import 'package:menwaal/features/tasks/data/task.dart';

abstract interface class SearchApi {
  Future<Map<String, dynamic>> searchRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  });
}

/// How a filter's results are ordered.
const filterSorts = [
  ('due', 'موعد'),
  ('priority', 'اولویت'),
  ('title', 'عنوان'),
  ('project', 'پروژه'),
];

/// How a filter's results are split into groups.
const filterGroups = [
  ('none', 'بدون گروه'),
  ('date', 'تاریخ'),
  ('priority', 'اولویت'),
  ('project', 'پروژه'),
  ('label', 'برچسب'),
];

class SearchPage {
  const SearchPage(this.tasks, this.hasMore);
  factory SearchPage.fromJson(Map<String, dynamic> json) => SearchPage([
    for (final t in json['tasks'] as List<dynamic>)
      Task.fromJson(t as Map<String, dynamic>),
  ], json['has_more'] as bool);
  final List<Task> tasks;
  final bool hasMore;
}
