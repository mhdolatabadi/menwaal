import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menwaal/core/api/api_client.dart';
import 'package:menwaal/features/calendar/calendar_events_controller.dart';
import 'package:menwaal/features/calendar_connections/calendar_connections.dart';
import 'package:menwaal/features/calendar_connections/calendar_feeds_section.dart';
import 'support/fake_calendar_events_api.dart';

class FailingFeedEventsApi extends FakeCalendarEventsApi {
  @override
  Future<Map<String, dynamic>> eventRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) {
    if (path.startsWith('/api/v1/calendar-feeds')) {
      throw const ApiException('unavailable', statusCode: 500);
    }
    return super.eventRequest(token, method, path, body: body);
  }
}

class FakeFeedsApi implements CalendarConnectionsApi {
  final feeds = <Map<String, dynamic>>[];
  final calls = <(String, String)>[];
  int _serial = 0;

  @override
  Future<Map<String, dynamic>> calendarRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    calls.add((method, path));
    const base = '/api/v1/calendar-feeds';
    if (path == base && method == 'GET') return {'feeds': feeds};
    if (path == base && method == 'POST') {
      final feed = {
        'id': 'feed-${++_serial}',
        'title': body!['title'],
        'event_count': 0,
        'last_push_at': null,
      };
      feeds.add(feed);
      return {'feed': feed, 'token': 'mvf_secret_$_serial'};
    }
    final id = Uri.parse(path).pathSegments[3];
    if (method == 'DELETE') {
      feeds.removeWhere((feed) => feed['id'] == id);
      return {};
    }
    return {
      'feed': feeds.singleWhere((feed) => feed['id'] == id),
      'token': 'mvf_rotated_${++_serial}',
    };
  }
}

void main() {
  test(
    'connected calendar events are read-only and shown beside own events',
    () async {
      final api = FakeCalendarEventsApi();
      api.rows.add({
        'id': 'own',
        'title': 'خودم',
        'start_at': '2026-12-08T06:00:00Z',
        'end_at': '2026-12-08T07:00:00Z',
        'time_zone': 'UTC',
        'version': 1,
      });
      api.feedRows.addAll([
        {
          'id': 'a',
          'feed_id': 'f',
          'title': 'Iris Daily',
          'start_at': '2026-12-08T04:30:00Z',
          'end_at': '2026-12-08T05:00:00Z',
          'all_day': false,
          'read_only': true,
        },
        {
          'id': 'b',
          'feed_id': 'f',
          'title': '',
          'start_at': '2026-12-08T08:00:00Z',
          'end_at': '2026-12-08T09:00:00Z',
          'all_day': false,
          'read_only': true,
        },
        {
          'id': 'c',
          'feed_id': 'f',
          'title': 'Holiday',
          'start_date': '2026-12-10',
          'end_date': '2026-12-11',
          'all_day': true,
          'read_only': true,
        },
      ]);
      final controller = CalendarEventsController(api: api, token: () => 'a');
      final events = await controller.load(
        DateTime.utc(2026, 12, 6),
        DateTime.utc(2026, 12, 13),
      );
      expect(events.map((e) => e.title), ['خودم', 'Iris Daily', 'مشغول']);
      expect(events.map((e) => e.readOnly), [false, true, true]);
      expect(events[1].id, 'feed-a');
      expect(events[1].localStart, DateTime.utc(2026, 12, 8, 4, 30).toLocal());
    },
  );

  test('a failing connected calendar does not hide own events', () async {
    final api = FailingFeedEventsApi();
    api.rows.add({
      'id': 'own',
      'title': 'خودم',
      'start_at': '2026-12-08T06:00:00Z',
      'end_at': '2026-12-08T07:00:00Z',
      'time_zone': 'UTC',
      'version': 1,
    });
    final controller = CalendarEventsController(api: api, token: () => 'a');
    final events = await controller.load(
      DateTime.utc(2026, 12, 6),
      DateTime.utc(2026, 12, 13),
    );
    expect(events.single.title, 'خودم');
  });

  testWidgets(
    'bridge token is shown once and feeds can be rotated or removed',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = FakeFeedsApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(20),
                children: [CalendarFeedsSection(api: api, token: () => 'a')],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ساخت پل و توکن'), findsOneWidget);

      await tester.tap(find.text('ساخت پل و توکن'));
      await tester.pumpAndSettle();
      expect(find.text('mvf_secret_1'), findsOneWidget);
      expect(find.text('تقویم کاری'), findsWidgets);
      expect(find.text('هنوز رویدادی دریافت نشده است.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('ذخیره کردم، پنهان کن'));
      await tester.pumpAndSettle();
      expect(find.text('mvf_secret_1'), findsNothing);

      await tester.tap(find.byTooltip('گزینه‌های پل'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ساخت توکن جدید'));
      await tester.pumpAndSettle();
      expect(find.text('mvf_rotated_2'), findsOneWidget);

      await tester.tap(find.byTooltip('گزینه‌های پل'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('حذف پل'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'حذف پل'));
      await tester.pumpAndSettle();
      expect(api.feeds, isEmpty);
      expect(find.text('mvf_rotated_2'), findsNothing);
      expect(find.byTooltip('گزینه‌های پل'), findsNothing);
      expect(api.calls.where((c) => c.$1 == 'DELETE'), hasLength(1));
    },
  );
}
