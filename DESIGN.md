---
name: Menval compact workspace
description: Approved Persian-first tactile task, habit and calendar workspace.
---

# Menval design system

The owner's November 2026 reference and subsequently approved interactive desktop
workspace are the visual authority. This replaces the older teal Material/bento
brief. The interface is an Operate surface: real planning data, fast capture,
readable content and consistent controls. No decorative illustrations, invented
statistics or additional dashboard cards.

## Shared controls

`lib/app/design_tokens.dart`, `controls.dart`, `palette.dart`, `soft.dart` and
`app_theme.dart` own geometry, states and color. Controls have a minimum 48px hit
area, 12px corners and 20px icons. Checkboxes share one 20px circular mark with a
14px check inside the 48px target, including task, subtask, checklist and habit
uses. Numeric and skipped habit states retain their meaning.

Raised controls sit above inset content wells. Press feedback sinks the surface;
keyboard focus has a visible 2px outline. Transitions take 120ms and respect reduced
motion. Disabled controls cannot act. Labels/tooltips describe icon-only actions.
Text uses bundled Vazirmatn, Persian-first RTL, and wraps or truncates safely.

## Palette

Current light: ground `#F1EDE9`, surface `#F2EEEB`, well `#EAE5E0`, ink
`#34332F`, muted `#6C6962`, primary `#5A564E`, light `#FFFDFA`, shade `#D2CCC6`.
Current dark: ground `#2B2C2D`, surface `#313233`, well `#262728`, ink
`#F0F0EE`, muted `#BDBFBE`, primary `#DCDDDC`, light `#424344`, shade `#202122`.
The neutral gray surfaces use soft shadows and restrained highlights.
Errors and task priorities retain distinct accessible semantic colors.

Appearance settings offer pomegranate/gold, navy/lime and graphite/gold
alongside the original palette. Palette and brightness are separate device
preferences. Light variants use deeper gold and green accents for contrast.

## Desktop composition

A flat right sidebar shows the Menval wordmark and three main destinations.
Projects, extra planning tools and account actions stay reachable in the tools drawer. Search sits at the top left; appearance is beside it. The rail is 208px
(or 176px on the smaller desktop), main content has generous side gutters and a
1160px maximum width. Content never stretches to the viewport edges.

Task lists use compact rows with the title, completion mark and time visible in
one scan. Simple rows are 52px; large text and meaningful metadata may grow them.
Rows rise slightly inside the inset list. The frame, rows and rectangular
controls on the task-list page share the 12px corner radius. Desktop list
actions use matching 48px icon targets, with visible focus and action tooltips.
Keep the toolbar and the persistent add control aligned with the list edges.
The desktop tasks heading is 22px, the editor title is 16px, and dense task
titles, property values and actions use a 14px body role. Secondary details
use the smaller theme role. Preserve system text scaling in both editor forms.
An opened task replaces the list inside the workspace. Its title, properties,
checklist, subtasks and save actions share one inset panel. Starting capture
or leaving the workspace protects unsaved edits. Today’s habit control rises
above the history and stays inset once the daily target is met.

## Capture and navigation

The plus is icon-only and contextual: task list creates a task, habits creates a
habit, calendar creates an independent calendar event. Capture opens inside the
page, retaining the surrounding list/grid. Task capture needs only a title;
date/time is optional. Failure preserves input, repeated submissions are guarded,
and uncertain recurring-task/habit/event creates reuse their original intent.
Task notes are not shown or edited; existing stored descriptions/checklists are
preserved. The workspace `q` shortcut opens task capture without stealing typing
or acting behind another route. Ctrl/Cmd+K opens search.

Phones retain the compact three-tab navigation with inset active tab, brand top
right, search top left, safe areas and bottom padding clearing the floating action.
Keyboard and large-text layouts must keep capture and remaining content usable.

## Habits and calendar

Habit rows are compact 52px rows with names kept visible while history scrolls.
History shows actual dated check-ins with synchronized scrolling. The owner removed
the 7/14/30 selector; history navigation never changes a stored check-in date. Boolean four-state and numeric habits,
reordering, filters and detail editing remain available.

The week has seven equal day columns, Saturday-first in Persian settings, and
shared time labels. Scheduled tasks and independent native events share overlap
lanes. Event capture/editing remains inline and retains the selected week.
Provider calendars remain read-only; native events have their own owner-scoped
persistent model. See `docs/native-calendar-events.md` for exact data behavior.

## Validation

Behavior tests cover creation/retry, draft protection, range date identity and
shared control semantics. Capture the actual Flutter app at 1440, 1024 and 320px,
light and dark, including keyboard/large-text conditions. Keep native Android
screenshot coverage, release web compilation and Android build gates. Mockups
alone do not constitute acceptance of the implementation.
