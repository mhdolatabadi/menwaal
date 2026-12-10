// Timing for the synthetic review fixture on Android and Web.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

class ReviewNavigationTiming extends StatefulWidget {
  const ReviewNavigationTiming({super.key, required this.child});

  final Widget child;

  @override
  State<ReviewNavigationTiming> createState() => _ReviewNavigationTimingState();
}

class _ReviewNavigationTimingState extends State<ReviewNavigationTiming> {
  Timer? _report;
  final _watch = Stopwatch();
  final _frames = <FrameTiming>[];
  int? _nextFrameUs;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onFrames);
  }

  void _onFrames(List<FrameTiming> timings) {
    if (_watch.isRunning) _frames.addAll(timings);
  }

  void _onTap() {
    _report?.cancel();
    _frames.clear();
    _nextFrameUs = null;
    _watch
      ..reset()
      ..start();
    final revision = ++_revision;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_revision == revision) _nextFrameUs = _watch.elapsedMicroseconds;
    });
    _report = Timer(const Duration(milliseconds: 750), () {
      _watch.stop();
      final work = _frames.map((frame) {
        final build = frame.buildDuration.inMicroseconds;
        final raster = frame.rasterDuration.inMicroseconds;
        return build > raster ? build : raster;
      }).toList()..sort();
      final sample = {
        'next_framework_frame_us': _nextFrameUs,
        'frames': work.length,
        'p95_cpu_or_raster_us': work.isEmpty
            ? null
            : work[(work.length * .95).ceil() - 1],
        'over_16_7ms': work.where((us) => us > 16667).length,
      };
      // A single line keeps the payload recoverable from adb logcat.
      debugPrintSynchronously('MENVAL_NAV_PERF ${jsonEncode(sample)}');
    });
  }

  @override
  void dispose() {
    _report?.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onFrames);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Listener(onPointerUp: (_) => _onTap(), child: widget.child);
}
