import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/core/calendar/calendar_scope.dart';
import 'package:menwaal/core/calendar/date_labels.dart';
import 'package:menwaal/core/text/persian_digits.dart';

import 'calendar_connections.dart';

/// A calendar the Menval server cannot reach (for example CalDAV on a private
/// network) is copied in by `calendar-bridge`, which pushes with a feed token.
class CalendarFeed {
  const CalendarFeed({
    required this.id,
    required this.title,
    required this.eventCount,
    this.lastPushAt,
  });
  factory CalendarFeed.fromJson(Map<String, dynamic> json) => CalendarFeed(
    id: json['id'] as String,
    title: json['title'] as String,
    eventCount: json['event_count'] as int? ?? 0,
    lastPushAt: DateTime.tryParse(json['last_push_at'] as String? ?? ''),
  );
  final String id, title;
  final int eventCount;
  final DateTime? lastPushAt;
}

class CalendarFeedsController extends ChangeNotifier {
  CalendarFeedsController({required this.api, required this.token});
  final CalendarConnectionsApi api;
  final String? Function() token;
  static const _path = '/api/v1/calendar-feeds';

  List<CalendarFeed> feeds = const [];
  bool busy = false, loaded = false, _disposed = false;
  String? error;

  /// The push token is returned once, after creation or rotation.
  ({String feedId, String token})? revealed;

  Future<void> _run(Future<void> Function(String session) action) async {
    final session = token();
    if (busy || _disposed || session == null) return;
    busy = true;
    error = null;
    _notify();
    try {
      await action(session);
    } on ApiException catch (failure) {
      if (token() == session) error = _message(failure);
    } catch (_) {
      if (token() == session) error = 'ارتباط با سرور برقرار نشد.';
    } finally {
      busy = false;
      _notify();
    }
  }

  String _message(ApiException failure) => switch (failure.code) {
    'calendar_feed_limit' => 'حداکثر پنج پل تقویم می‌توانید بسازید.',
    'invalid_calendar_feed' => 'نام پل باید بین ۱ تا ۱۰۰ نویسه باشد.',
    'rate_limited' => 'درخواست‌ها زیاد شده‌اند. کمی بعد دوباره تلاش کنید.',
    'not_found' => 'این پل دیگر وجود ندارد.',
    _ => 'درخواست انجام نشد. دوباره تلاش کنید.',
  };

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _refresh(String session) async {
    final data = await api.calendarRequest(session, 'GET', _path);
    if (token() != session) return;
    feeds = [
      for (final row in data['feeds'] as List? ?? const [])
        CalendarFeed.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
    loaded = true;
  }

  Future<void> load() => _run(_refresh);

  Future<void> create(String title) => _run((session) async {
    final data = await api.calendarRequest(
      session,
      'POST',
      _path,
      body: {'title': title.trim()},
    );
    final feed = CalendarFeed.fromJson(
      Map<String, dynamic>.from(data['feed'] as Map),
    );
    revealed = (feedId: feed.id, token: data['token'] as String);
    await _refresh(session);
  });

  Future<void> rotate(CalendarFeed feed) => _run((session) async {
    final data = await api.calendarRequest(
      session,
      'POST',
      '$_path/${Uri.encodeComponent(feed.id)}/token',
    );
    revealed = (feedId: feed.id, token: data['token'] as String);
    await _refresh(session);
  });

  Future<void> delete(CalendarFeed feed) => _run((session) async {
    await api.calendarRequest(
      session,
      'DELETE',
      '$_path/${Uri.encodeComponent(feed.id)}',
    );
    if (revealed?.feedId == feed.id) revealed = null;
    await _refresh(session);
  });

  void hideToken() {
    revealed = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class CalendarFeedsSection extends StatefulWidget {
  const CalendarFeedsSection({
    super.key,
    required this.api,
    required this.token,
  });
  final CalendarConnectionsApi api;
  final String? Function() token;

  @override
  State<CalendarFeedsSection> createState() => _CalendarFeedsSectionState();
}

class _CalendarFeedsSectionState extends State<CalendarFeedsSection> {
  late final controller = CalendarFeedsController(
    api: widget.api,
    token: widget.token,
  );
  final _title = TextEditingController(text: 'تقویم کاری');

  @override
  void initState() {
    super.initState();
    controller.load();
  }

  @override
  void dispose() {
    controller.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _delete(CalendarFeed feed) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('حذف «${feed.title}»؟'),
        content: const Text(
          'رویدادهای این پل از منوال پاک می‌شوند و توکن آن دیگر کار نمی‌کند. تقویم اصلی تغییری نمی‌کند.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف پل'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await controller.delete(feed);
  }

  String _status(BuildContext context, CalendarFeed feed) {
    final last = feed.lastPushAt?.toLocal();
    if (last == null) return 'هنوز رویدادی دریافت نشده است.';
    final settings = CalendarScope.of(context);
    return 'آخرین همگام‌سازی ${formatDate(last, settings)} ${formatTime(last)} · '
        '${persianDigits(feed.eventCount)} رویداد';
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final theme = Theme.of(context);
      final busy = controller.busy;
      final revealed = controller.revealed;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('پل تقویم (CalDAV)', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'برای تقویمی که سرور منوال به آن دسترسی ندارد، مثل Zimbra داخل شبکهٔ سازمان. '
            'برنامهٔ calendar-bridge روی سیستم شما تقویم را می‌خواند و با توکن پل به منوال می‌فرستد؛ '
            'رمز تقویم از سیستم شما خارج نمی‌شود. رویدادها در تقویم منوال فقط خواندنی‌اند.',
            style: theme.textTheme.bodyMedium,
          ),
          if (controller.error case final message?) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ],
          if (revealed != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'توکن پل فقط همین یک بار نمایش داده می‌شود. آن را در فایلی روی سیستمی که bridge را اجرا می‌کند ذخیره کنید.',
                    ),
                    const SizedBox(height: 12),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: SelectableText(
                        revealed.token,
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: revealed.token),
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('توکن کپی شد.')),
                              );
                            }
                          },
                          icon: const Icon(Icons.copy),
                          label: const Text('کپی توکن'),
                        ),
                        TextButton(
                          onPressed: controller.hideToken,
                          child: const Text('ذخیره کردم، پنهان کن'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          for (final feed in controller.feeds)
            ListTile(
              contentPadding: EdgeInsets.zero,
              minVerticalPadding: 12,
              leading: const Icon(Icons.sync_alt),
              title: Text(feed.title),
              subtitle: Text(_status(context, feed)),
              trailing: PopupMenuButton<String>(
                tooltip: 'گزینه‌های پل',
                enabled: !busy,
                onSelected: (action) => action == 'rotate'
                    ? controller.rotate(feed)
                    : _delete(feed),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rotate', child: Text('ساخت توکن جدید')),
                  PopupMenuItem(value: 'delete', child: Text('حذف پل')),
                ],
              ),
            ),
          if (controller.loaded && controller.feeds.length < 5) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _title,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'نام پل'),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                onPressed: busy ? null : () => controller.create(_title.text),
                icon: const Icon(Icons.add_link),
                label: const Text('ساخت پل و توکن'),
              ),
            ),
          ],
        ],
      );
    },
  );
}
