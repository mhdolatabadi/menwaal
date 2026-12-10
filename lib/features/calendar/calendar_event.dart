import 'package:menwaal/features/tasks/data/task.dart' show dateKey;

/// An appointment owned by the current account, independent of task completion.
class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    required this.timeZone,
    required this.version,
    this.repeatUntil,
    this.repeatWeekdays = 0,
    this.seriesStart,
    this.seriesEnd,
    this.readOnly = false,
  });

  factory CalendarEvent.fromJson(Map<String, dynamic> json) => CalendarEvent(
    id: json['id'] as String,
    title: json['title'] as String,
    start: DateTime.parse(json['start_at'] as String),
    end: DateTime.parse(json['end_at'] as String),
    timeZone: json['time_zone'] as String,
    version: json['version'] as int,
    repeatUntil: DateTime.tryParse(json['repeat_until'] as String? ?? ''),
    repeatWeekdays: json['repeat_weekdays'] as int? ?? 0,
    seriesStart: DateTime.tryParse(json['series_start_at'] as String? ?? ''),
    seriesEnd: DateTime.tryParse(json['series_end_at'] as String? ?? ''),
  );

  /// A timed event pushed by a calendar bridge (`/api/v1/calendar-feeds`).
  /// Returns null for all-day entries, which the time grid does not show.
  static CalendarEvent? fromFeedJson(Map<String, dynamic> json) {
    final start = DateTime.tryParse(json['start_at'] as String? ?? '');
    final end = DateTime.tryParse(json['end_at'] as String? ?? '');
    if (json['all_day'] == true || start == null || end == null) return null;
    final title = (json['title'] as String? ?? '').trim();
    return CalendarEvent(
      id: 'feed-${json['id']}',
      title: title.isEmpty ? 'مشغول' : title,
      start: start,
      end: end,
      timeZone: 'UTC',
      version: 0,
      readOnly: true,
    );
  }

  final String id, title, timeZone;
  final DateTime start, end;
  final int version, repeatWeekdays;
  final DateTime? repeatUntil, seriesStart, seriesEnd;

  /// Events from a connected calendar cannot be edited in Menval.
  final bool readOnly;

  DateTime get editorStart => (seriesStart ?? start).toLocal();
  DateTime get editorEnd => (seriesEnd ?? end).toLocal();
  String get occurrenceKey =>
      repeatUntil == null ? id : '$id-${start.millisecondsSinceEpoch}';
  DateTime get localStart => start.toLocal();
  DateTime get localEnd => end.toLocal();
}

class CalendarEventDraft {
  const CalendarEventDraft({
    required this.title,
    required this.start,
    required this.end,
    required this.timeZone,
    this.repeatUntil,
    this.repeatWeekdays = 0,
  });
  final String title, timeZone;
  final DateTime start, end;
  final DateTime? repeatUntil;
  final int repeatWeekdays;
  Map<String, Object?> toJson() => {
    'title': title.trim(),
    'start_at': start.toUtc().toIso8601String(),
    'end_at': end.toUtc().toIso8601String(),
    'time_zone': timeZone,
    'repeat_until': repeatUntil == null ? null : dateKey(repeatUntil!),
    if (repeatUntil != null) 'repeat_weekdays': repeatWeekdays,
  };
}
