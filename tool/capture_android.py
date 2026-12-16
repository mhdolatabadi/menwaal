"""Capture the offline fixture on an ephemeral CI emulator, including OS insets."""
import json
import os
import pathlib
import re
import subprocess
import statistics
import struct
import time
import xml.etree.ElementTree as ET

OUT = pathlib.Path('.impeccable/android-review')
OUT.mkdir(parents=True, exist_ok=True)


def adb(*args):
    return subprocess.check_output(['adb', *args])


def window_xml():
    for _ in range(10):
        try:
            # A failed UIAutomator dump can exit zero and leave an old file.
            # Never navigate from that stale accessibility snapshot.
            adb('shell', 'rm', '-f', '/sdcard/window.xml')
            adb('shell', 'uiautomator', 'dump', '/sdcard/window.xml')
            xml = adb('shell', 'cat', '/sdcard/window.xml')
            ET.fromstring(xml)
            return xml
        except (subprocess.CalledProcessError, ET.ParseError):
            time.sleep(2)
    raise RuntimeError('Emulator accessibility tree did not become available')


def capture(name):
    time.sleep(2)
    clear_launcher_anr()
    print(f'Capture: {name}', flush=True)
    (OUT / f'{name}.png').write_bytes(adb('exec-out', 'screencap', '-p'))



def png_dimensions(data):
    """Read the PNG IHDR, rejecting a truncated or unexpected capture."""
    if (len(data) < 24 or data[:8] != b'\x89PNG\r\n\x1a\n'
            or data[12:16] != b'IHDR'):
        raise ValueError('Android screenshot is not a valid PNG header')
    return struct.unpack('>II', data[16:24])


def capture_narrow(name):
    """Gate a real 320px emulator capture, restoring OS display settings."""
    adb('shell', 'wm', 'size', '320x740')
    adb('shell', 'wm', 'density', '160')
    try:
        time.sleep(3)
        capture(name)
        image = (OUT / f'{name}.png').read_bytes()
        dimensions = png_dimensions(image)
        if dimensions != (320, 740):
            raise RuntimeError(
                f'{name} was captured at {dimensions}, expected (320, 740)')
    finally:
        adb('shell', 'wm', 'size', 'reset')
        adb('shell', 'wm', 'density', 'reset')
        time.sleep(2)


def clear_launcher_anr(xml=None):
    # API 35's launcher may ANR during font/density changes on hosted runners.
    # Only handle this known system launcher dialog; never hide a Menval ANR.
    if xml is None:
        xml = window_xml()
    root = ET.fromstring(xml)
    if not any(n.get('text') == "Quickstep isn't responding" for n in root.iter('node')):
        return False
    for node in root.iter('node'):
        if node.get('resource-id') == 'android:id/aerr_wait':
            # Density changes can leave the system launcher permanently stuck.
            # Restart only that identified package; preserve Menval's process/state.
            adb('shell', 'am', 'force-stop', 'com.android.launcher3')
            adb('shell', 'am', 'start', '-n',
                'ir.mhdolatabadi.menwaal/.MainActivity')
            time.sleep(2)
            return True
    return False


def matching_nodes(xml, label):
    # Material may merge a navigation/header label into a multi-line semantic
    # description (including badges). Match the complete line, not substrings.
    matches = [
        node for node in ET.fromstring(xml).iter('node')
        if node.get('enabled') == 'true'
        and any(label in value.splitlines() for value in
                (node.get('text', ''), node.get('content-desc', '')))
    ]
    def action_order(node):
        bounds = list(map(int, re.findall(r'-?\d+', node.get('bounds', ''))))
        area = ((bounds[2] - bounds[0]) * (bounds[3] - bounds[1])
                if len(bounds) == 4 else float('inf'))
        # A modal barrier can share its dismiss label with the close icon.
        # Its full-screen center is inside the sheet and does not dismiss it.
        return node.get('clickable') != 'true', area
    return sorted(matches, key=action_order)


def tap(label, *, wait_for=None):
    for _ in range(12):
        xml = window_xml()
        (OUT / 'last-window.xml').write_bytes(xml)
        if clear_launcher_anr(xml):
            continue
        if wait_for is not None and matching_nodes(xml, wait_for):
            return
        nodes = matching_nodes(xml, label)
        if nodes:
            node = nodes[0]
            x1, y1, x2, y2 = map(int, re.findall(r'\d+', node.get('bounds')))
            adb('shell', 'input', 'tap', str((x1+x2)//2), str((y1+y2)//2))
            if wait_for is None:
                return
        time.sleep(1)
    visible = [
        value
        for node in ET.fromstring(xml).iter('node')
        for value in (node.get('text', ''), node.get('content-desc', ''))
        if value
    ]
    raise RuntimeError(
        f'Accessible action did not reach expected state: {label} -> {wait_for}; '
        f'visible: {visible}')


def open_drawer():
    # Closing account/export routes can reveal the already-open drawer.
    # Tapping the hidden menu button again would fail despite a valid screen.
    if matching_nodes(window_xml(), 'حساب و تنظیمات'):
        return
    tap('منوال', wait_for='حساب و تنظیمات')



def scroll_to(label, *, upward=True):
    size = re.search(r'(\d+)x(\d+)', adb('shell', 'wm', 'size').decode())
    width, height = map(int, size.groups())
    start, end = (0.78, 0.30) if upward else (0.30, 0.78)
    for _ in range(8):
        if matching_nodes(window_xml(), label):
            return
        adb('shell', 'input', 'swipe', str(width//2), str(int(height*start)),
            str(width//2), str(int(height*end)), '350')
        time.sleep(1)
    raise RuntimeError(f'Calendar review could not reveal: {label}')


def start_fixture():
    adb('install', '-r', 'build/app/outputs/flutter-apk/app-debug.apk')
    adb('shell', 'am', 'start', '-n', 'ir.mhdolatabadi.menwaal/.MainActivity')
    time.sleep(8)


def navigation_summary(lines):
    samples = [json.loads(line) for line in lines]
    metrics = []
    for offset, label in enumerate(('Calendar', 'Habits', 'Tasks')):
        group = samples[offset::3]
        latency = [row['next_framework_frame_us'] / 1000 for row in group
                   if row['next_framework_frame_us'] is not None]
        slow = sum(row['over_16_7ms'] for row in group)
        frames = sum(row['frames'] for row in group)
        first = (f'{statistics.median(latency):.0f} ms median, {max(latency):.0f} ms max'
                 if latency else 'no framework timing')
        metrics.append(f'{label}: {first} ({len(latency)}/{len(group)} taps), {slow}/{frames} frames over 16.7 ms')
    return ' | '.join(metrics)


def measure_navigation():
    # Wait for the app's accessibility tree before sampling any frames.
    tabs = ('تقویم', 'عادت‌ها', 'کارها')
    for _ in range(12):
        xml = window_xml()
        (OUT / 'last-window.xml').write_bytes(xml)
        if clear_launcher_anr(xml):
            continue
        nodes = {label: matching_nodes(xml, label) for label in tabs}
        if all(nodes.values()):
            break
        time.sleep(1)
    else:
        raise RuntimeError('Navigation benchmark could not find all three tabs')

    points = {}
    for label, matches in nodes.items():
        x1, y1, x2, y2 = map(int, re.findall(r'\d+', matches[0].get('bounds')))
        points[label] = (str((x1+x2)//2), str((y1+y2)//2))
    labels = tabs * 3
    before = adb('logcat', '-d', '-s', 'flutter:I').count(b'MENVAL_NAV_PERF ')
    for label in labels:
        adb('shell', 'input', 'tap', *points[label])
        time.sleep(1)
    log = adb('logcat', '-d', '-s', 'flutter:I')
    lines = [line.split(b'MENVAL_NAV_PERF ', 1)[1]
             for line in log.splitlines() if b'MENVAL_NAV_PERF ' in line][before:]
    if len(lines) != len(labels):
        raise RuntimeError(f'Expected {len(labels)} navigation samples, got {len(lines)}')
    (OUT / 'navigation-perf.ndjson').write_bytes(b'\n'.join(lines) + b'\n')
    print(f'::notice title=Android tab navigation (debug emulator)::{navigation_summary(lines)}', flush=True)


def measure_scroll(surface, gestures):
    """Measure inputs on the already opened offline fixture."""
    marker = b'MENVAL_SCROLL_PERF '
    before = adb('logcat', '-d', '-s', 'flutter:I').count(marker)
    for x1, y1, x2, y2 in gestures:
        adb('shell', 'input', 'swipe', str(x1), str(y1), str(x2), str(y2), '360')
        time.sleep(1)
    log = adb('logcat', '-d', '-s', 'flutter:I')
    lines = [line.split(marker, 1)[1] for line in log.splitlines()
             if marker in line][before:]
    if len(lines) != len(gestures):
        raise RuntimeError(f'{surface}: expected {len(gestures)} samples, got {len(lines)}')
    (OUT / f'{surface}-scroll-perf.ndjson').write_bytes(b'\n'.join(lines) + b'\n')
    samples = [json.loads(line) for line in lines]
    slow = sum(row['over_16_7ms'] for row in samples)
    frames = sum(row['frames'] for row in samples)
    print(f'::notice title={surface} scrolling::{slow}/{frames} frames over 16.7 ms',
          flush=True)


def measure_habit_history():
    nodes = matching_nodes(window_xml(), 'مطالعهٔ روزانه')
    if not nodes:
        raise RuntimeError('Habit history benchmark could not find the first row')
    x1, y1, x2, y2 = map(int, re.findall(r'\d+', nodes[0].get('bounds')))
    width, _ = struct.unpack('>II', adb('exec-out', 'screencap', '-p')[16:24])
    # The Persian name is pinned on the right, with the scrollable dates
    # to its left. Swipe within the history rather than the pinned today cell.
    y = (y1 + y2) // 2
    left, right = int(width * .24), min(x1, int(width * .43))
    measure_scroll('habit-history', [(left, y, right, y), (right, y, left, y)] * 3)


def capture_core():
    if os.environ.get('MENVAL_CAPTURE_GROUP') == 'core':
        measure_navigation()
    capture('weaving-light')
    capture_narrow('today-320-light')
    adb('shell', 'cmd', 'uimode', 'night', 'yes')
    capture('weaving-dark')
    capture_narrow('today-320-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.3')
    capture('today-font-1_3-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('weaving-large-text')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    time.sleep(2)
    # Review the actual approved destinations, including narrow RTL and 2x text.
    # Week navigation is present in both the compact agenda and the wide grid.
    tap('تقویم', wait_for='هفتهٔ قبل')
    capture('approved-week-dark')
    capture_narrow('approved-week-320-dark')
    adb('shell', 'cmd', 'uimode', 'night', 'no')
    capture('approved-week-light')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('approved-week-large-text')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    tap('عادت‌ها', wait_for='مطالعهٔ روزانه')
    capture('approved-habits-light')
    if os.environ.get('MENVAL_CAPTURE_GROUP') == 'core':
        measure_habit_history()
    capture_narrow('approved-habits-320-light')
    adb('shell', 'cmd', 'uimode', 'night', 'yes')
    capture('approved-habits-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('approved-habits-large-text')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    tap('کارها')
    # Android's accessibility dump omits empty EditText hints. The submit
    # action identifies the opened inline composer without depending on one.
    tap('کار جدید', wait_for='ثبت کار')
    capture('approved-task-inline-dark')
    tap('بستن افزودن کار', wait_for='منوال')
    time.sleep(2)
    capture('tasks-dark')
    tap('مطالعهٔ فصل اول کتاب')
    capture('editor-dark')
    adb('shell', 'input', 'keyevent', '4')
    time.sleep(2)
    open_drawer()
    capture('drawer-dark')


def capture_planning():
    adb('shell', 'cmd', 'uimode', 'night', 'yes')
    open_drawer()
    tap('پروژهٔ شخصی')
    capture('scrum-backlog-light')
    adb('shell', 'cmd', 'uimode', 'night', 'yes')
    capture('scrum-backlog-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('scrum-backlog-large-text')
    tap('اسپرینت تازه')
    capture('scrum-sprint-editor-large-text')
    tap('انصراف')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    time.sleep(2)
    tap('شروع اسپرینت')
    tap('شروع')
    tap('برد اسپرینت')
    capture('scrum-board-dark')
    adb('shell', 'wm', 'size', '1920x1200')
    adb('shell', 'wm', 'density', '160')
    time.sleep(3)
    tap('برد اسپرینت')
    capture('scrum-board-wide')
    adb('shell', 'wm', 'size', 'reset')
    adb('shell', 'wm', 'density', 'reset')
    time.sleep(3)
    tap('گزارش و مرور')
    capture('scrum-report-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('scrum-report-large-text')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')


def capture_account():
    adb('shell', 'cmd', 'uimode', 'night', 'yes')
    open_drawer()
    tap('حساب و تنظیمات')
    tap('نمایش و تقویم')
    capture('appearance-phone-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('appearance-phone-large-text')
    tap('بستن')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    time.sleep(2)
    # Explicit synthetic export payload; OS document-provider choice is real.
    tap('حساب و تنظیمات')
    tap('خروجی داده‌های من')
    capture('export-initial-dark')
    tap('آماده‌سازی خروجی')
    capture('export-ready-dark')
    tap('ذخیرهٔ فایل')
    capture('export-android-picker')
    adb('shell', 'input', 'keyevent', '4')
    time.sleep(2)
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('export-large-text')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    adb('shell', 'wm', 'size', '1920x1200')
    adb('shell', 'wm', 'density', '160')
    time.sleep(3)
    capture('export-wide-dark')

    # Search and recurrence use only the explicit synthetic fixture account above.
    tap('بستن')
    adb('shell', 'wm', 'size', 'reset')
    adb('shell', 'wm', 'density', 'reset')
    time.sleep(3)
    open_drawer()
    # Wait for the account route before selecting its calendar entry. A drawer
    # tap can return while Flutter is still animating the route transition.
    tap('حساب و تنظیمات', wait_for='اتصال تقویم‌ها')
    tap('اتصال تقویم‌ها', wait_for='حساب Google متصل است.')
    adb('shell', 'cmd', 'uimode', 'night', 'no')
    capture('calendar-phone-light')
    scroll_to('جلسهٔ مطالعه')
    capture('calendar-events-phone-light')
    scroll_to('Google Calendar', upward=False)
    adb('shell', 'cmd', 'uimode', 'night', 'yes')
    capture('calendar-phone-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.3')
    capture('calendar-phone-font-1_3-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('calendar-phone-large-text-dark')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    adb('shell', 'wm', 'size', '1920x1200')
    adb('shell', 'wm', 'density', '160')
    time.sleep(3)
    capture('calendar-wide-dark')
    adb('shell', 'wm', 'size', 'reset')
    adb('shell', 'wm', 'density', 'reset')
    adb('shell', 'input', 'keyevent', '4')
    time.sleep(3)
    open_drawer()
    tap('جست‌وجو', wait_for='پاک کردن عبارت')
    capture('search-phone-ime-dark')
    # Submit an actual search through the keyboard instead of opening a saved
    # filter. The preview has one priority-one task for the recurrence review.
    adb('shell', 'input', 'text', 'p1')
    adb('shell', 'input', 'keyevent', '66')
    scroll_to('مطالعهٔ فصل اول کتاب')
    capture('search-phone-dark')
    adb('shell', 'cmd', 'uimode', 'night', 'no')
    capture('search-phone-light')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('search-phone-large-text')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    adb('shell', 'wm', 'size', '1920x1200')
    adb('shell', 'wm', 'density', '160')
    time.sleep(3)
    capture('search-wide-light')
    adb('shell', 'wm', 'size', 'reset')
    adb('shell', 'wm', 'density', 'reset')
    time.sleep(3)
    scroll_to('مطالعهٔ فصل اول کتاب')
    tap('مطالعهٔ فصل اول کتاب')
    tap('تکرار کار')
    tap('تنظیم تکرار')
    capture('recurrence-editor-phone-light')
    adb('shell', 'settings', 'put', 'system', 'font_scale', '2.0')
    capture('recurrence-editor-large-text')

GROUPS = {'core': capture_core, 'planning': capture_planning,
          'account': capture_account}


def capture_review():
    group = os.environ.get('MENVAL_CAPTURE_GROUP', 'all')
    if group != 'all' and group not in GROUPS:
        raise ValueError(f'Unknown Android capture group: {group}')
    start_fixture()
    for name, review in GROUPS.items():
        if group in ('all', name):
            review()


def restore_emulator_settings():
    """Restore every system setting touched by the capture workflow."""
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0')
    adb('shell', 'wm', 'size', 'reset')
    adb('shell', 'wm', 'density', 'reset')
    adb('shell', 'cmd', 'uimode', 'night', 'no')


def main():
    try:
        capture_review()
    finally:
        restore_emulator_settings()


if __name__ == '__main__':
    main()
