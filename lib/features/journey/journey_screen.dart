import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/core/calendar/calendar_settings.dart';
import 'package:menwaal/core/text/persian_digits.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/tasks/data/task.dart';

/// Only the web companion path replaces the usual home screen.
bool isJourneyPath(bool web, String path) =>
    web && (path == '/journey' || path == '/journey/');

/// Count leaf tasks only, so a parent and its children are not counted twice.
List<Task> journeySteps(List<Task> tasks) {
  final parents = tasks
      .map((task) => task.parentId)
      .whereType<String>()
      .toSet();
  return [
    for (final task in tasks)
      if (!parents.contains(task.id) && !task.hasSubtasks) task,
  ];
}

/// An independent web destination using the existing authenticated account.
class JourneyScreen extends StatefulWidget {
  const JourneyScreen({
    super.key,
    required this.projectsApi,
    required this.tasksApi,
    required this.token,
    required this.accountId,
    required this.onLogout,
    this.settings,
  });

  final ProjectsApi projectsApi;
  final TasksApi tasksApi;
  final String? Function() token;
  final String accountId;
  final Future<void> Function() onLogout;
  final CalendarSettingsStore? settings;

  @override
  State<JourneyScreen> createState() => _JourneyScreenState();
}

class _JourneyScreenState extends State<JourneyScreen> {
  late final _settings = widget.settings ?? SecureCalendarSettingsStore();
  final _destination = TextEditingController();
  final _reason = TextEditingController();
  List<Project> _projects = [];
  List<Task> _steps = [];
  String? _project;
  String? _error;
  bool _busy = true;
  bool _saved = false;
  int _generation = 0;

  String get _selectionKey => 'journey.${widget.accountId}.selection';
  String _goalKey(String project) =>
      'journey.${widget.accountId}.$project.goal';

  String _token() {
    final token = widget.token();
    if (token == null) throw StateError('Session missing');
    return token;
  }

  @override
  void initState() {
    super.initState();
    _loadProjects();
  }

  @override
  void dispose() {
    _generation++;
    _destination.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _loadProjects() async {
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final projects = (await widget.projectsApi.listProjects(
        _token(),
      )).where((p) => !p.isFolder && !p.isArchived && !p.isInbox).toList();
      String? previous;
      try {
        previous = await _settings.read(_selectionKey);
      } catch (_) {
        // Storage may be disabled; the route still works for this session.
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _projects = projects;
        _project = null;
        _steps = [];
        _destination.clear();
        _reason.clear();
        _saved = false;
        _busy = false;
      });
      if (projects.any((p) => p.id == previous)) {
        await _select(previous!);
      }
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _busy = false;
        _error = 'دریافت پروژه‌ها ممکن نشد. دوباره تلاش کنید.';
      });
    }
  }

  Future<void> _select(String id) async {
    final generation = ++_generation;
    setState(() {
      _project = id;
      _steps = [];
      _error = null;
      _busy = true;
      _saved = false;
      _destination.clear();
      _reason.clear();
    });
    try {
      String? raw;
      try {
        raw = await _settings.read(_goalKey(id));
        await _settings.write(_selectionKey, id);
      } catch (_) {
        // The server's tasks do not depend on local goal storage.
      }
      final steps = journeySteps(
        await widget.tasksApi.listTasks(_token(), id, showCompleted: true),
      );
      if (!mounted || generation != _generation) return;
      if (raw != null) {
        try {
          final goal = jsonDecode(raw) as Map<String, dynamic>;
          _destination.text = goal['destination'] as String? ?? '';
          _reason.text = goal['reason'] as String? ?? '';
          _saved = _destination.text.trim().isNotEmpty;
        } catch (_) {
          // An invalid local setting must never hide the project's tasks.
        }
      }
      setState(() {
        _steps = steps;
        _busy = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _busy = false;
        _error = 'دریافت کارهای پروژه ممکن نشد.';
      });
    }
  }

  Future<void> _saveGoal() async {
    final id = _project;
    if (id == null || _destination.text.trim().isEmpty) return;
    final generation = _generation;
    try {
      await _settings.write(
        _goalKey(id),
        jsonEncode({
          'destination': _destination.text.trim(),
          'reason': _reason.text.trim(),
        }),
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _saved = true;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ذخیرهٔ محلی مقصد ممکن نشد.')),
      );
    }
  }

  Future<void> _toggle(Task step) async {
    final id = _project;
    if (_busy || id == null) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (step.isCompleted) {
        await widget.tasksApi.reopenTask(_token(), step.id);
      } else {
        await widget.tasksApi.closeTask(_token(), step.id);
      }
      final steps = journeySteps(
        await widget.tasksApi.listTasks(_token(), id, showCompleted: true),
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _steps = steps;
        _busy = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _busy = false;
        _steps = [];
        _error = 'وضعیت کار تأیید نشد. مسیر را دوباره بارگیری کنید.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ground = dark ? const Color(0xff172b2b) : const Color(0xfff4f0e4);
    final ink = dark ? const Color(0xffe9ede0) : const Color(0xff263e36);
    final accent = dark ? const Color(0xffa7d5ad) : const Color(0xff356749);
    final done = _steps.where((task) => task.isCompleted).length;
    final remaining = _steps.length - done;
    final destination = _destination.text.trim();
    return Scaffold(
      backgroundColor: ground,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'مسیر رهایی',
                            style: TextStyle(
                              color: ink,
                              fontSize: 25,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'بارگیری دوباره',
                          onPressed: _busy
                              ? null
                              : () {
                                  final id = _project;
                                  if (id == null) {
                                    _loadProjects();
                                  } else {
                                    _select(id);
                                  }
                                },
                          icon: Icon(Icons.refresh, color: ink),
                        ),
                        IconButton(
                          tooltip: 'خروج از حساب منوال',
                          onPressed: _busy ? null : widget.onLogout,
                          icon: Icon(Icons.logout, color: ink),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      key: ValueKey(_project),
                      initialValue: _project,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'پروژهٔ منوال',
                      ),
                      items: [
                        for (final project in _projects)
                          DropdownMenuItem(
                            value: project.id,
                            child: Text(
                              project.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (id) {
                              if (id != null) _select(id);
                            },
                    ),
                    if (_busy) ...[
                      const SizedBox(height: 12),
                      const LinearProgressIndicator(),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!, style: TextStyle(color: ink)),
                    ],
                    if (_project == null && !_busy && _error == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Text(
                          _projects.isEmpty
                              ? 'ابتدا در منوال یک پروژه بسازید.'
                              : 'پروژه‌ای انتخاب کنید که پایان آن برایتان معنا دارد.',
                          style: TextStyle(color: ink),
                        ),
                      ),
                    if (_project != null && _error == null) ...[
                      const SizedBox(height: 24),
                      if (!_saved) ...[
                        TextField(
                          controller: _destination,
                          enabled: !_busy,
                          maxLength: 120,
                          decoration: const InputDecoration(
                            labelText: 'مقصد؛ مثلاً فارغ‌التحصیلی',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _reason,
                          enabled: !_busy,
                          maxLength: 240,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'چرا این مقصد برایم مهم است؟',
                          ),
                        ),
                        FilledButton(
                          onPressed: _busy ? null : _saveGoal,
                          child: const Text('ترسیم مسیر'),
                        ),
                      ] else ...[
                        Text(
                          destination,
                          style: TextStyle(
                            color: ink,
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_reason.text.trim().isNotEmpty)
                          Text(
                            _reason.text.trim(),
                            style: TextStyle(color: ink, height: 1.8),
                          ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() => _saved = false),
                            child: const Text('ویرایش مقصد'),
                          ),
                        ),
                        if (_steps.isEmpty && !_busy)
                          Text(
                            'هنوز قدمی در این پروژه تعریف نشده است.',
                            style: TextStyle(color: ink),
                          ),
                        if (_steps.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text(
                            '${persianDigits(done)} قدم طی شده · '
                            '${persianDigits(remaining)} قدم باقی مانده',
                            style: TextStyle(color: ink),
                          ),
                          const SizedBox(height: 18),
                          for (var i = 0; i < _steps.length; i++)
                            _JourneyStep(
                              task: _steps[i],
                              index: i,
                              accent: accent,
                              ink: ink,
                              enabled: !_busy,
                              onTap: () => _toggle(_steps[i]),
                            ),
                          _Horizon(
                            destination: destination,
                            complete: remaining == 0,
                            ink: ink,
                            accent: accent,
                          ),
                        ],
                        const SizedBox(height: 12),
                        Text(
                          'قدم‌ها از کارهای بدون زیرکار حساب می‌شوند؛ '
                          'این شاخص، پیشرفت کارهاست نه میزان درآمد یا آزادی مالی. '
                          'مقصد فقط در همین مرورگر ذخیره می‌شود.',
                          style: TextStyle(
                            color: ink,
                            fontSize: 12,
                            height: 1.8,
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _JourneyStep extends StatelessWidget {
  const _JourneyStep({
    required this.task,
    required this.index,
    required this.accent,
    required this.ink,
    required this.enabled,
    required this.onTap,
  });

  final Task task;
  final int index;
  final Color accent;
  final Color ink;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final complete = task.isCompleted;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 72,
          height: 84,
          child: CustomPaint(
            painter: _TrailPainter(
              odd: index.isOdd,
              complete: complete,
              accent: accent,
              ink: ink,
            ),
          ),
        ),
        Expanded(
          child: CheckboxListTile(
            contentPadding: const EdgeInsetsDirectional.only(end: 4),
            controlAffinity: ListTileControlAffinity.trailing,
            value: complete,
            onChanged: enabled ? (_) => onTap() : null,
            activeColor: accent,
            title: Text(
              task.title,
              style: TextStyle(
                color: ink,
                decoration: complete ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TrailPainter extends CustomPainter {
  const _TrailPainter({
    required this.odd,
    required this.complete,
    required this.accent,
    required this.ink,
  });

  final bool odd;
  final bool complete;
  final Color accent;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.width * (odd ? .72 : .28);
    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..quadraticBezierTo(mid, size.height * .15, mid, size.height / 2)
      ..quadraticBezierTo(mid, size.height * .85, size.width / 2, size.height);
    canvas.drawPath(
      path,
      Paint()
        ..color = complete ? accent : ink.withValues(alpha: .24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      Offset(mid, size.height / 2),
      6,
      Paint()..color = complete ? accent : ink.withValues(alpha: .55),
    );
  }

  @override
  bool shouldRepaint(covariant _TrailPainter oldDelegate) =>
      oldDelegate.odd != odd ||
      oldDelegate.complete != complete ||
      oldDelegate.accent != accent ||
      oldDelegate.ink != ink;
}

class _Horizon extends StatelessWidget {
  const _Horizon({
    required this.destination,
    required this.complete,
    required this.ink,
    required this.accent,
  });

  final String destination;
  final bool complete;
  final Color ink;
  final Color accent;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [accent.withValues(alpha: .03), accent.withValues(alpha: .17)],
      ),
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
    ),
    child: Column(
      children: [
        Icon(Icons.wb_sunny_outlined, size: 58, color: accent),
        const SizedBox(height: 12),
        Text(
          complete ? 'تمام قدم‌های فعلی طی شدند' : 'افق پیش رو',
          textAlign: TextAlign.center,
          style: TextStyle(color: ink, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Text(
          destination,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: ink,
            fontSize: 24,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}
