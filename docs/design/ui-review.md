# Visual and performance review

[DESIGN.md](../../DESIGN.md) is the source for appearance. Use the same offline fixture, viewport, density, font scale, browser/device, theme and date when comparing revisions. The [reference captures](screenshots/) are examples from the workspace fixture. They are refreshed when the corresponding UI lands and are separate from CI artifacts.

## Review matrix

| Surface | Inspect in the build |
| --- | --- |
| Startup, sign-in, registration, backend status | Mark and theme from the first paint, autofill, validation, error copy, offline startup, keyboard and safe area |
| Shell, sidebar, account and appearance | RTL order, selected and focus states, narrow navigation, overlay dismissal, every shipped palette |
| Tasks, projects, archived projects, labels and board | Long and empty lists, completion and reopening, drag/drop, dense rows, grouping, insets and available height |
| Task editor, quick add, date/time, repeat, sections and labels | Desktop side panel, mobile keyboard, focus order, editable dates and times, validation, cancel/save and unsaved drafts |
| Week and month calendar, event editor and calendar connections | Edge and overlapping events, selected day, visible titles, all-day overflow, drag selection, overnight spans, provider connection/error states |
| Habits, history, habit details and Loop import | Today first, long scrollable history, active depth, large text, file selection/errors and repeated import |
| Search, import/export, sync and offline state | Loading/empty/error states, keyboard, rapid query changes, paginated results, stale data and reconnect |

Review the desktop layout and 320–390 logical pixels, 1× and 2× text, keyboard and Android system bars, RTL with mixed Latin/Persian strings, reduced motion and keyboard focus. Inspect touched palettes against the current theme tokens. For dimensions, compare screenshots at 1:1, then assert critical geometry in widget tests so regressions fail without human inspection. Use screenshot artifacts for colors, depth, typography and rendering differences. Attach exceptions by surface and state rather than treating an untested state as passed.

## Capture and measure

- Generate widget captures with `CAPTURE_GLASS_UI=1 flutter test test/desktop_workspace_test.dart test/glass_layout_test.dart`. The output is `.impeccable/review/`; CI uploads it as `menval-ui-review`. Replace corresponding files under `docs/design/screenshots/` when refreshing the reference set.
- For Android capture and system inset coverage, use the three CI groups in [CI](../ci.md). Collect timing samples from the same emulator/device and build mode on both revisions. Use a profile build on a representative device before drawing conclusions about release performance. The offline fixture emits `MENVAL_NAV_PERF` for frame timing analysis.
- Build the web fixture with `flutter build web --release --no-web-resources-cdn --target tool/scrum_preview.dart`, then serve `build/web` on localhost. Run `node tool/review_web_navigation.cjs http://127.0.0.1:8765/` with `playwright-core` on the Node module path and Chromium installed (override with `CHROMIUM_PATH`). It discards one warm-up round at each width and returns three repetitions of each tab switch. Compare first-frame and largest gap samples; browser animation frame intervals include scheduling and differ from Flutter build/raster work. Run the same command against both revisions on an idle host.
- Also exercise dense scroll, overlapping event cards, and text input on the shipping client with DevTools. Record the device, refresh rate, build mode, fixture and sample count. Use UI/raster traces when investigating expensive builds, layout or paint. Record gaps over 34 ms and investigate regressions. Use the measured base revision to judge regressions rather than requiring identical numbers on unrelated machines.
- Update the icon from `web/icons/icon.svg`, regenerate its PNG targets with `tool/render_icons.js`, and compare the inline loading and Flutter header marks. Verify the 32 px favicon and launcher safe area.

## December 2026 review

| Surface | Observation |
| --- | --- |
| Week calendar | Fixed flush edge cards, inconsistent card radii, nested day shading and timed-card fills matching the well. Removed a horizontal scroller with no scrollable extent and grouped all-day tasks in one pass. Month view and drag/overnight behavior have separate tests. |
| Tasks, detail, navigation | Workspace fixtures cover the three tabs, desktop detail/editor, mobile quick add, and large text. The captures include the fixed desktop Add task action, completed-history controls, and inset task-list wells from PRs #347, #349 and #351. |
| Habits | Current day is more prominent in the fixture. The dense history view still needs native touch/scroll measurements with a long import. |
| Search | The fetch path discards stale responses and pages in groups of 50. Result de-duplication scans the accumulated list for each incoming row; profile large result sets before changing the layout or cache. |
| Auth and settings | Sign-in uses a constrained scrollable safe area and offers autofill. Calendar connections rebuild their route when the completion code changes. Check this flow on device with the keyboard open when reviewing account settings. |
| Projects, board, labels, calendar connections, export and offline | Source and test inventory reviewed. Current screenshots cover the main workspace and task editor; the auxiliary routes still need fresh visual evidence for all themes and interaction states. Connected calendar all-day items also need a dedicated review of placement and overflow. |

This review used synthetic data. Live OAuth, system keyboard/insets on native Android, and performance on a physical Android device were not exercised in this environment.

### Web navigation measurements

Headless Chromium 156 on the same Linux host, with release fixtures, DPR 1 and one warm-up round at each width. The base is `9ef2e4a`. The current sample is the calendar review commit `4bc6675`, before integrating the task-list changes. Each row includes three switches to each of Calendar, Habits and Tasks.

| Width (CSS px) | Revision | Switches | Median first frame (ms) | Largest frame gap (ms) | Gaps over 34 ms |
| --- | --- | --- | --- | --- | --- |
| 390 | base | 9 | 9.4 | 178.5 | 23 |
| 390 | current | 9 | 7.1 | 185.6 | 23 |
| 1440 | base | 9 | 0.4 | 19.0 | 0 |
| 1440 | current | 9 | 0.6 | 19.5 | 0 |

These samples describe the browser fixture on this host. Mobile-sized browsing still shows long frame gaps. The sample is too small to establish a reliable speedup, and desktop timings do not estimate Android rendering performance.

## Scroll performance fixture

Build the web fixture with `flutter build web --release --no-web-resources-cdn --target tool/scrum_preview.dart --dart-define=REVIEW_DENSE=true`.
Run `node tool/review_web_scroll.cjs http://127.0.0.1:8765/` against each revision.
The fixture adds 32 habits with 90 days of history and 80 tasks. The runner
checks that the first gesture changes the rendered view. It records six
measured swipes each for tasks, the calendar, and both axes of habit history
at a 390×844 viewport after warming up each surface.

The Android core capture uploads `habit-history-scroll-perf.ndjson`. It
records Flutter build/raster work from the first movement through fling
settling. This is debug emulator evidence. For release comparisons, build
and install the same offline fixture in profile mode on a representative
physical device, compare the same gestures and fixture data, and retain the
raw samples. For broad regression checks, run the navigation benchmark
alongside scroll and repeat on both code revisions. Browser frame intervals
measure scheduling and do not estimate native Android GPU or input latency.

### Scroll comparison for #362

Chromium 156 headless on one Linux host, two sequential runs after builds
finished. The baseline uses `5364582` with the same fixture and runner.
Each row reports six swipes per revision. The frame-gap metric is the
median of the longest browser animation-frame interval in each swipe.

| Surface | Baseline gap (ms) | Updated gap (ms) | Baseline intervals over 34 ms | Updated intervals over 34 ms |
| --- | ---: | ---: | ---: | ---: |
| Tasks | 200.3 | 208.8 | 23 / 108 | 21 / 109 |
| Calendar | 200.5 | 201.3 | 23 / 110 | 22 / 109 |
| Habits, vertical | 397.2 | 320.2 | 18 / 25 | 21 / 28 |
| Habits, horizontal | 304.1 | 265.1 | 19 / 36 | 24 / 42 |

Historical controls retain their outline, semantics, and hit targets. Only
today keeps the blurred inset mark. The worst gaps in the typical habit
swipe fell, but most habit intervals still exceeded 34 ms, so the results do
not establish consistently smooth scrolling. Task and calendar differences
are small compared with run-to-run variance. An earlier navigation run after
the lane synchronization change found 9 over-34 ms intervals on narrow web
in each revision and zero on desktop, across nine transitions per viewport.
These browser results cannot establish improvements on physical Android.

### Habit well painting comparison for #364

With the same Chromium 156 headless fixture on one Linux host, the runner
was restricted to the two habit workloads. The baseline was `d1df14a`.
Each number in the gap columns is the median of the longest frame interval
from each of six measured swipes.

| Surface | Baseline gap (ms) | Gradient rim gap (ms) | Baseline intervals over 34 ms | Gradient rim intervals over 34 ms |
| --- | ---: | ---: | ---: | ---: |
| Habits, vertical | 371.5 | 208.2 | 18 / 25 | 31 / 75 |
| Habits, horizontal | 299.5 | 148.0 | 20 / 35 | 36 / 102 |

The gradient rim keeps the inset lighting while removing the blurred
cutouts from the scrolling well. This reduced the longest typical gaps and
increased the number of frames captured. The remaining gaps and the
headless renderer limit conclusions about real-device smoothness.
