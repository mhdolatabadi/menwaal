import 'package:flutter/material.dart';
import 'package:menwaal/app/controls.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/date_labels.dart';
import 'package:menwaal/core/calendar/time_zone.dart';
import 'package:menwaal/features/calendar/calendar_event.dart';
import 'package:menwaal/features/calendar/calendar_events_controller.dart';
import 'package:menwaal/features/tasks/presentation/due_picker.dart';

/// Inline capture keeps the timetable visible and retains input after failure.
class CalendarEventComposer extends StatefulWidget {
  const CalendarEventComposer({
    super.key,
    required this.controller,
    required this.day,
    required this.onSaved,
    required this.onCancel,
    required this.onDeleted,
    this.existing,
    this.initialRange,
  });
  final CalendarEventsController controller;
  final DateTime day;
  final CalendarEvent? existing;
  final (int, int)? initialRange;
  final VoidCallback onSaved, onCancel;
  final ValueChanged<CalendarEvent> onDeleted;
  @override
  State<CalendarEventComposer> createState() => _CalendarEventComposerState();
}

class _CalendarEventComposerState extends State<CalendarEventComposer> {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _start = TextEditingController(
    text: _clock(widget.existing?.editorStart, widget.initialRange?.$1 ?? 540),
  );
  late final _end = TextEditingController(
    text: _clock(widget.existing?.editorEnd, widget.initialRange?.$2 ?? 600),
  );
  late DateTime _day = dayOf(widget.existing?.editorStart ?? widget.day);
  late final int _endDayOffset = widget.existing == null
      ? 0
      : daysBetween(widget.existing!.editorStart, widget.existing!.editorEnd);
  late bool _weekly = widget.existing?.repeatUntil != null;
  late DateTime? _repeatUntil = widget.existing?.repeatUntil;
  late int _weekdayMask = widget.existing?.repeatWeekdays ?? 0;

  int get _selectedWeekdays =>
      _weekdayMask == 0 ? 1 << (_day.weekday - 1) : _weekdayMask;

  Future<void> _pickDay({required bool end}) async {
    final day = await showCalendarDayPicker(
      context,
      initial: end ? _repeatUntil ?? _day : _day,
    );
    if (!mounted || day == null) return;
    setState(() {
      if (end) {
        _repeatUntil = day;
      } else {
        _day = day;
      }
    });
  }

  final _attempt = CalendarEventCreateAttempt();
  final _titleFocus = FocusNode();
  String? _validation;
  static String _clock(DateTime? t, int fallback) {
    final minutes = t == null ? fallback : t.hour * 60 + t.minute;
    return '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _titleFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _start.dispose();
    _end.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  int? _minute(String value, {bool allowMidnight = false}) {
    final normalized = value.trim().replaceAllMapped(RegExp('[۰-۹٠-٩]'), (m) {
      final c = m[0]!.codeUnitAt(0);
      return '${c >= 0x6f0 ? c - 0x6f0 : c - 0x660}';
    });
    final match = RegExp(r'^(\d{1,2}):?(\d{2})$').firstMatch(normalized);
    if (match == null) return null;
    final h = int.parse(match[1]!), m = int.parse(match[2]!);
    if (allowMidnight && h == 24 && m == 0) return 1440;
    return h < 24 && m < 60 ? h * 60 + m : null;
  }

  Future<void> _save() async {
    if (widget.controller.saving) return;
    final start = _minute(_start.text);
    final end = _minute(_end.text, allowMidnight: widget.existing == null);
    if (_title.text.trim().isEmpty ||
        start == null ||
        end == null ||
        (_endDayOffset == 0 && end <= start)) {
      setState(
        () => _validation = _title.text.trim().isEmpty
            ? 'عنوان رویداد را بنویسید.'
            : 'زمان را مثل ۰۹۳۰ یا ۰۹:۳۰ وارد کنید. پایان باید بعد از شروع باشد.',
      );
      return;
    }
    if (_weekly && (_repeatUntil == null || _repeatUntil!.isBefore(_day))) {
      setState(
        () => _validation =
            'تاریخ پایان تکرار را در روز شروع یا بعد از آن انتخاب کنید.',
      );
      return;
    }
    if (_weekly) {
      final firstOffset = List.generate(7, (offset) => offset).firstWhere(
        (offset) =>
            _selectedWeekdays & (1 << ((_day.weekday - 1 + offset) % 7)) != 0,
      );
      if (daysBetween(_day, _repeatUntil!) < firstOffset) {
        setState(
          () => _validation =
              'در این بازه هیچ‌کدام از روزهای انتخاب‌شده قرار ندارند.',
        );
        return;
      }
    }
    final begin = DateTime(
      _day.year,
      _day.month,
      _day.day,
      start ~/ 60,
      start % 60,
    );
    final finish = DateTime(
      _day.year,
      _day.month,
      _day.day + _endDayOffset + end ~/ 1440,
      end % 1440 ~/ 60,
      end % 60,
    );
    // Reject a normalized DST gap rather than silently moving the appointment.
    if (begin.hour != start ~/ 60 ||
        begin.minute != start % 60 ||
        finish.hour != end % 1440 ~/ 60 ||
        finish.minute != end % 60) {
      setState(
        () => _validation =
            'این ساعت در منطقهٔ زمانی دستگاه وجود ندارد. ساعت دیگری انتخاب کنید.',
      );
      return;
    }
    setState(() => _validation = null);
    final zone = widget.existing?.timeZone ?? await deviceTimeZone();
    if (!mounted) return;
    final saved = await widget.controller.save(
      CalendarEventDraft(
        title: _title.text,
        start: begin,
        end: finish,
        timeZone: zone,
        repeatUntil: _weekly ? _repeatUntil : null,
        repeatWeekdays: _weekly ? _selectedWeekdays : 0,
      ),
      existing: widget.existing,
      attempt: _attempt,
    );
    if (mounted && saved != null) widget.onSaved();
  }

  late final _googleSyncEnabled =
      widget.existing == null || widget.existing!.repeatUntil != null
      ? Future.value(false)
      : widget.controller.googleSyncEnabled();

  Future<void> _syncGoogle(CalendarEvent event) async {
    if (_title.text.trim() != event.title ||
        _start.text != _clock(event.editorStart, 540) ||
        _end.text != _clock(event.editorEnd, 600) ||
        _day != dayOf(event.editorStart) ||
        _weekly) {
      setState(() => _validation = 'اول تغییرهای رویداد را ذخیره کنید.');
      return;
    }
    final result = await widget.controller.syncGoogleEvent(event, (
      calendars,
    ) async {
      if (!mounted) return null;
      return showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('همگام‌سازی رویداد با Google'),
          children: [
            for (final (id, name) in calendars)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, id),
                child: Text(name),
              ),
          ],
        ),
      );
    });
    if (!mounted) return;
    if (result == null) {
      widget.onSaved();
    } else if (result.isNotEmpty) {
      setState(() => _validation = result);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final busy = widget.controller.saving,
          settings = CalendarScope.of(context);
      final error = _validation ?? widget.controller.error;
      return SoftWell(
        radius: 16,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('event-title'),
                    controller: _title,
                    focusNode: _titleFocus,
                    maxLength: 200,
                    enabled: !busy,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: widget.existing == null
                          ? 'رویداد جدید'
                          : 'ویرایش رویداد',
                      counterText: '',
                    ),
                    onSubmitted: (_) => _save(),
                  ),
                ),
                const SizedBox(width: 8),
                MenvalIconButton(
                  tooltip: 'ذخیرهٔ رویداد',
                  icon: Icons.check_rounded,
                  primary: true,
                  onPressed: busy ? null : _save,
                ),
                MenvalIconButton(
                  tooltip: 'بستن فرم رویداد',
                  icon: Icons.close_rounded,
                  onPressed: busy ? null : widget.onCancel,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  key: const ValueKey('event-day'),
                  onPressed: busy ? null : () => _pickDay(end: false),
                  child: Text(
                    'از ${formatDate(_day, settings, withWeekday: true)}',
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: TextField(
                    key: const ValueKey('event-start'),
                    controller: _start,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'شروع',
                      hintText: '09:00',
                    ),
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: TextField(
                    key: const ValueKey('event-end'),
                    controller: _end,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'پایان',
                      hintText: '10:00',
                    ),
                  ),
                ),
                if (widget.existing != null)
                  MenvalIconButton(
                    tooltip: 'حذف رویداد',
                    icon: Icons.delete_outline_rounded,
                    onPressed: busy
                        ? null
                        : () async {
                            final event = widget.existing!;
                            if (await widget.controller.setDeleted(
                                  event,
                                  true,
                                ) &&
                                mounted) {
                              widget.onDeleted(event);
                            }
                          },
                  ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilterChip(
                label: const Text('هر هفته'),
                selected: _weekly,
                onSelected: busy
                    ? null
                    : (value) => setState(() => _weekly = value),
              ),
            ),
            if (widget.existing case final event?)
              FutureBuilder<bool>(
                future: _googleSyncEnabled,
                builder: (context, snapshot) => snapshot.data != true
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: busy ? null : () => _syncGoogle(event),
                          icon: const Icon(Icons.sync),
                          label: const Text('همگام‌سازی با Google'),
                        ),
                      ),
              ),
            if (_weekly) ...[
              Wrap(
                spacing: 6,
                children: [
                  for (var offset = 0; offset < 7; offset++)
                    _weekdayChip((settings.weekStart - 1 + offset) % 7, busy),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  onPressed: busy ? null : () => _pickDay(end: true),
                  child: Text(
                    _repeatUntil == null
                        ? 'انتخاب تاریخ پایان تکرار'
                        : 'تا ${formatDate(_repeatUntil!, settings)}',
                  ),
                ),
              ),
              if (widget.existing?.repeatUntil != null)
                const Text(
                  'ویرایش یا حذف روی همهٔ وقوع‌های این رویداد اعمال می‌شود.',
                ),
            ],
            if (_endDayOffset > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'پایان: ${formatDate(DateTime(_day.year, _day.month, _day.day + _endDayOffset), settings)}',
                ),
              ),
            if (busy)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
  Widget _weekdayChip(int index, bool busy) {
    final bit = 1 << index;
    final selected = _selectedWeekdays & bit != 0;
    return FilterChip(
      label: Text(weekdayNames[index]),
      selected: selected,
      onSelected: busy || (selected && _selectedWeekdays == bit)
          ? null
          : (_) => setState(() => _weekdayMask = _selectedWeekdays ^ bit),
    );
  }
}
