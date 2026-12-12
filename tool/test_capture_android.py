"""Host-side regressions for the native capture driver's semantic navigation."""
import importlib.util
import pathlib
import subprocess
import struct
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    'capture_android', pathlib.Path(__file__).with_name('capture_android.py'))
capture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)


def tree(*nodes):
    return ('<hierarchy>' + ''.join(
        f'<node enabled="{enabled}" clickable="{clickable}" '
        f'content-desc="{label}" bounds="[0,0][100,100]" />'
        for label, enabled, clickable in nodes) + '</hierarchy>').encode()


class CaptureNavigationTest(unittest.TestCase):
    def test_navigation_summary_groups_samples_by_destination(self):
        rows = [
            b'{"next_framework_frame_us": 10000, "frames": 2, "over_16_7ms": 0}',
            b'{"next_framework_frame_us": 50000, "frames": 3, "over_16_7ms": 2}',
            b'{"next_framework_frame_us": null, "frames": 0, "over_16_7ms": 0}',
        ] * 3
        self.assertIn('Calendar: 10 ms median, 10 ms max (3/3 taps), 0/6', capture.navigation_summary(rows))
        self.assertIn('Habits: 50 ms median, 50 ms max (3/3 taps), 6/9', capture.navigation_summary(rows))
        self.assertIn('Tasks: no framework timing (0/3 taps)', capture.navigation_summary(rows))


    def test_merged_labels_match_complete_lines_and_prefer_action(self):
        xml = tree(('عنوان', 'true', 'false'),
                   ('عنوان&#10;برگه ۲ از ۴', 'true', 'true'),
                   ('عنوان', 'false', 'true'))
        nodes = capture.matching_nodes(xml, 'عنوان')
        self.assertEqual(len(nodes), 2)
        self.assertEqual(nodes[0].get('clickable'), 'true')
        self.assertEqual(capture.matching_nodes(xml, 'عنوا'), [])

    def test_close_targets_icon_instead_of_full_screen_modal_barrier(self):
        xml = ('<hierarchy><node content-desc="بستن" enabled="true" '
               'clickable="true" bounds="[0,0][1080,2280]" />'
               '<node content-desc="بستن" enabled="true" clickable="true" '
               'bounds="[900,100][1000,200]" /></hierarchy>').encode()
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(capture, 'OUT', pathlib.Path(directory)), \
                patch.object(capture, 'window_xml', return_value=xml), \
                patch.object(capture, 'adb') as adb:
            capture.tap('بستن')
        adb.assert_called_once_with('shell', 'input', 'tap', '950', '150')

    def test_dump_removes_old_snapshot_before_reading(self):
        calls = []
        def adb(*args):
            calls.append(args)
            if args[:2] == ('shell', 'cat'):
                return b'<hierarchy />'
            return b''
        with patch.object(capture, 'adb', side_effect=adb):
            capture.window_xml()
        self.assertEqual(calls[0], ('shell', 'rm', '-f', '/sdcard/window.xml'))
        self.assertEqual(calls[1][1], 'uiautomator')
        self.assertEqual(calls[2][1], 'cat')

    def test_missing_fresh_dump_is_retried_instead_of_using_stale_tree(self):
        reads = 0
        def adb(*args):
            nonlocal reads
            if args[:2] == ('shell', 'cat'):
                reads += 1
                if reads == 1:
                    raise subprocess.CalledProcessError(1, args)
                return b'<hierarchy />'
            return b''
        with patch.object(capture, 'adb', side_effect=adb), \
                patch.object(capture.time, 'sleep'):
            self.assertEqual(capture.window_xml(), b'<hierarchy />')
        self.assertEqual(reads, 2)

    def test_tap_waits_for_confirmed_state_before_returning(self):
        before = tree(('مکث', 'true', 'true'))
        after = tree(('شروع تمرکز', 'true', 'true'))
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(capture, 'OUT', pathlib.Path(directory)), \
                patch.object(capture, 'window_xml', side_effect=[before, after]), \
                patch.object(capture, 'adb') as adb, \
                patch.object(capture.time, 'sleep'):
            capture.tap('مکث', wait_for='شروع تمرکز')
        adb.assert_called_once_with('shell', 'input', 'tap', '50', '50')

    def test_png_dimensions_reads_real_header_and_rejects_invalid_data(self):
        png = (b'\x89PNG\r\n\x1a\n'
               + struct.pack('>I', 13) + b'IHDR'
               + struct.pack('>II', 320, 740))
        self.assertEqual(capture.png_dimensions(png), (320, 740))
        with self.assertRaises(ValueError):
            capture.png_dimensions(b'not a PNG')
        with self.assertRaises(ValueError):
            capture.png_dimensions(png[:16])

    def test_narrow_capture_checks_size_and_always_resets_display(self):
        png = (b'\x89PNG\r\n\x1a\n'
               + struct.pack('>I', 13) + b'IHDR'
               + struct.pack('>II', 320, 740))
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(capture, 'OUT', pathlib.Path(directory)), \
                patch.object(capture, 'adb') as adb, \
                patch.object(capture.time, 'sleep'):
            with patch.object(capture, 'capture', side_effect=lambda name:
                    (capture.OUT / f'{name}.png').write_bytes(png)):
                capture.capture_narrow('today-320')
        self.assertEqual(adb.call_args_list[0].args,
                         ('shell', 'wm', 'size', '320x740'))
        self.assertEqual(adb.call_args_list[-2].args,
                         ('shell', 'wm', 'size', 'reset'))
        self.assertEqual(adb.call_args_list[-1].args,
                         ('shell', 'wm', 'density', 'reset'))

    def test_narrow_capture_failure_still_restores_display(self):
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(capture, 'OUT', pathlib.Path(directory)), \
                patch.object(capture, 'adb') as adb, \
                patch.object(capture.time, 'sleep'), \
                patch.object(capture, 'capture', side_effect=RuntimeError('adb failed')):
            with self.assertRaisesRegex(RuntimeError, 'adb failed'):
                capture.capture_narrow('today-320')
        self.assertEqual(adb.call_args_list[-2].args,
                         ('shell', 'wm', 'size', 'reset'))
        self.assertEqual(adb.call_args_list[-1].args,
                         ('shell', 'wm', 'density', 'reset'))

    def test_existing_drawer_needs_no_hidden_menu_tap(self):
        with patch.object(capture, 'window_xml', return_value=tree(
                ('حساب و تنظیمات', 'true', 'true'))), \
                patch.object(capture, 'tap') as tap:
            capture.open_drawer()
        tap.assert_not_called()


    def test_launcher_anr_recovers_only_the_identified_system_package(self):
        xml = b'<hierarchy><node text="Quickstep isn&#39;t responding" /><node resource-id="android:id/aerr_wait" bounds="[0,0][100,100]" /></hierarchy>'
        with patch.object(capture, 'adb') as adb, \
                patch.object(capture.time, 'sleep'):
            self.assertTrue(capture.clear_launcher_anr(xml))
        self.assertEqual(adb.call_args_list[0].args,
                         ('shell', 'am', 'force-stop', 'com.android.launcher3'))
        with patch.object(capture, 'adb') as adb:
            self.assertFalse(capture.clear_launcher_anr(
                b'<hierarchy><node text="Menval isn&#39;t responding" /></hierarchy>'))
        adb.assert_not_called()

    def test_navigation_benchmark_waits_for_all_tabs_before_sampling(self):
        ready = tree(*[(label, 'true', 'true')
                       for label in ('تقویم', 'عادت‌ها', 'کارها')])
        # Samples carry the fields the app logs, so the summary can be built.
        sample = b'{"next_framework_frame_us": 12000, "frames": 2, "over_16_7ms": 0}'
        samples = (b'MENVAL_NAV_PERF ' + sample + b'\n') * 9
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(capture, 'OUT', pathlib.Path(directory)), \
                patch.object(capture, 'window_xml',
                             side_effect=[tree(), ready]) as snapshot, \
                patch.object(capture.time, 'sleep'), \
                patch.object(capture, 'adb', side_effect=[b''] * 10 + [samples]):
            capture.measure_navigation()
            self.assertEqual(
                (pathlib.Path(directory) / 'navigation-perf.ndjson').read_bytes(),
                (sample + b'\n') * 9)
        self.assertEqual(snapshot.call_count, 2)

    def test_scroll_benchmark_reports_only_new_scroll_samples(self):
        sample = b'{"frames": 2, "over_16_7ms": 0}'
        marker = b'MENVAL_SCROLL_PERF '
        old = marker + sample + b'\n'
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(capture, 'OUT', pathlib.Path(directory)), \
                patch.object(capture.time, 'sleep'), \
                patch.object(capture, 'adb', side_effect=[old, b'', old + old]) as adb:
            capture.measure_scroll('habit-history', [(1, 2, 3, 4)])
            self.assertEqual(adb.call_args_list[1].args,
                             ('shell', 'input', 'swipe', '1', '2', '3', '4', '360'))
            self.assertEqual(
                (pathlib.Path(directory) / 'habit-history-scroll-perf.ndjson').read_bytes(),
                sample + b'\n')

    def test_capture_groups_preserve_every_original_screenshot_once(self):
        expected = ['weaving-light', 'today-320-light', 'weaving-dark', 'today-320-dark', 'today-font-1_3-dark', 'weaving-large-text', 'approved-week-dark', 'approved-week-320-dark', 'approved-week-light', 'approved-week-large-text', 'approved-habits-light', 'approved-habits-320-light', 'approved-habits-dark', 'approved-habits-large-text', 'approved-task-inline-dark', 'tasks-dark', 'editor-dark', 'drawer-dark', 'scrum-backlog-light', 'scrum-backlog-dark', 'scrum-backlog-large-text', 'scrum-sprint-editor-large-text', 'scrum-board-dark', 'scrum-board-wide', 'scrum-report-dark', 'scrum-report-large-text', 'appearance-phone-dark', 'appearance-phone-large-text', 'export-initial-dark', 'export-ready-dark', 'export-android-picker', 'export-large-text', 'export-wide-dark', 'calendar-phone-light', 'calendar-events-phone-light', 'calendar-phone-dark', 'calendar-phone-font-1_3-dark', 'calendar-phone-large-text-dark', 'calendar-wide-dark', 'search-phone-ime-dark', 'search-phone-dark', 'search-phone-light', 'search-phone-large-text', 'search-wide-light', 'recurrence-editor-phone-light', 'recurrence-editor-large-text']
        actual = []
        for group in capture.GROUPS:
            with patch.dict(capture.os.environ, {'MENVAL_CAPTURE_GROUP': group}), \
                    patch.object(capture, 'start_fixture'), \
                    patch.object(capture, 'measure_navigation'), \
                    patch.object(capture, 'measure_habit_history'), \
                    patch.object(capture, 'adb'), \
                    patch.object(capture, 'tap'), \
                    patch.object(capture, 'open_drawer'), \
                    patch.object(capture, 'scroll_to'), \
                    patch.object(capture.time, 'sleep'), \
                    patch.object(capture, 'capture', side_effect=actual.append), \
                    patch.object(capture, 'capture_narrow', side_effect=actual.append):
                capture.capture_review()
        self.assertEqual(sorted(actual), sorted(expected))
        self.assertEqual(len(actual), len(set(actual)))

    def test_invalid_capture_group_fails_before_installing_fixture(self):
        with patch.dict(capture.os.environ, {'MENVAL_CAPTURE_GROUP': 'typo'}), \
                patch.object(capture, 'start_fixture') as start:
            with self.assertRaises(ValueError):
                capture.capture_review()
        start.assert_not_called()

    def test_main_restores_emulator_after_success(self):
        with patch.object(capture, 'capture_review') as review, \
                patch.object(capture, 'adb') as adb:
            capture.main()
        review.assert_called_once_with()
        self.assertEqual(adb.call_args_list, [
            unittest.mock.call('shell', 'settings', 'put', 'system', 'font_scale', '1.0'),
            unittest.mock.call('shell', 'wm', 'size', 'reset'),
            unittest.mock.call('shell', 'wm', 'density', 'reset'),
            unittest.mock.call('shell', 'cmd', 'uimode', 'night', 'no'),
        ])

    def test_main_restores_emulator_and_propagates_capture_failure(self):
        with patch.object(capture, 'capture_review', side_effect=RuntimeError('navigation failed')), \
                patch.object(capture, 'adb') as adb:
            with self.assertRaisesRegex(RuntimeError, 'navigation failed'):
                capture.main()
        self.assertEqual(adb.call_count, 4)


if __name__ == '__main__':
    unittest.main()
