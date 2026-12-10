import 'package:flutter/material.dart';
import 'package:menwaal/app/press_depth.dart';
import 'package:menwaal/app/soft.dart';
import 'package:menwaal/app/spacing.dart';
import 'package:menwaal/core/text/persian_digits.dart';
import 'package:menwaal/core/widgets/hover_reveal.dart';
import 'package:menwaal/features/labels/application/labels_controller.dart';
import 'package:menwaal/features/labels/data/label.dart';
import 'package:menwaal/features/labels/presentation/label_widgets.dart';
import 'package:menwaal/features/search/filter_editor.dart';
import 'package:menwaal/features/search/search.dart';
import 'package:menwaal/features/projects/application/projects_controller.dart';
import 'package:menwaal/features/projects/data/project.dart';
import 'package:menwaal/features/projects/presentation/project_editor.dart';
import 'package:menwaal/features/projects/presentation/project_messages.dart';
import 'package:menwaal/features/tasks/presentation/due_tasks_view.dart';

/// The navigation list: Inbox, the views across projects, favourites,
/// the project tree and labels, with the account pinned
/// under it. Used as the phone drawer and the wide-screen sidebar, on the
/// soft ground: compact rows in labelled groups, the open row standing up
/// as a raised pill and everything else flat.
class ProjectSidebar extends StatelessWidget {
  const ProjectSidebar({
    super.key,
    required this.controller,
    required this.selectedId,
    required this.onSelect,
    required this.onOpenArchived,
    required this.header,
    this.tools,
    this.account,
    this.selectedView,
    this.onSelectView,
    this.viewCounts = const {},
    this.labels,
    this.selectedLabelId,
    this.onSelectLabel,
    this.filters,
    this.onSelectFilter,
    this.onNewFilter,
  });

  final ProjectsController controller;
  final String? selectedId;
  final ValueChanged<Project> onSelect;
  final VoidCallback onOpenArchived;

  /// The app's name and search, at the top.
  final Widget header;

  /// Destinations that are not lists, such as Focus, under the views.
  final List<Widget>? tools;

  /// The account row, pinned at the very bottom.
  final Widget? account;

  /// The view across projects that is open, if any.
  final DueView? selectedView;
  final ValueChanged<DueView>? onSelectView;

  /// Open-task counts shown beside views, such as today's.
  final Map<DueView, int> viewCounts;

  /// The account's labels, listed under the projects.
  final LabelsController? labels;
  final String? selectedLabelId;
  final ValueChanged<Label>? onSelectLabel;

  /// The account's saved filters, listed above the labels.
  final FiltersController? filters;
  final ValueChanged<SavedFilter>? onSelectFilter;

  /// Starts a new filter from the sidebar.
  final VoidCallback? onNewFilter;

  @override
  Widget build(BuildContext context) {
    return _Folding(
      builder: (context, open, toggle) => ListenableBuilder(
        listenable: Listenable.merge([controller, ?filters]),
        builder: (context, _) {
          final inbox = controller.inbox;
          final favorites = controller.favorites;
          final tree = controller.tree;
          final tools = this.tools ?? const <Widget>[];
          final account = this.account;
          return SidebarTheme(
            child: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(
                        Space.md,
                        Space.md,
                        Space.md,
                        Space.lg,
                      ),
                      children:
                          <Widget>[
                                header,
                                const SizedBox(height: Space.md),
                                if (inbox != null)
                                  _ProjectTile(
                                    project: inbox,
                                    icon: Icons.inbox_outlined,
                                    selected: inbox.id == selectedId,
                                    onTap: () => onSelect(inbox),
                                    controller: controller,
                                  ),
                                if (onSelectView != null)
                                  for (final view in DueView.values)
                                    SidebarRow(
                                      key: ValueKey('view-${view.name}'),
                                      selected: view == selectedView,
                                      child: ListTile(
                                        selected: view == selectedView,
                                        leading: Icon(view.icon),
                                        title: Text(view.title),
                                        trailing: SidebarCount(
                                          viewCounts[view],
                                        ),
                                        onTap: () => onSelectView!(view),
                                      ),
                                    ),
                                if (controller.error != null &&
                                    controller.projects.isEmpty)
                                  _LoadError(onRetry: controller.load),
                                if (tools.isNotEmpty) ...[
                                  const _SectionTitle('ابزارها'),
                                  ...tools,
                                ],
                                if (favorites.isNotEmpty) ...[
                                  const _SectionTitle('علاقه‌مندی‌ها'),
                                  for (final project in favorites)
                                    _ProjectTile(
                                      key: ValueKey('favorite-${project.id}'),
                                      project: project,
                                      selected: project.id == selectedId,
                                      onTap: () => onSelect(project),
                                      controller: controller,
                                    ),
                                ],
                                _SectionTitle(
                                  'پروژه‌ها',
                                  open: open('projects'),
                                  onToggle: () => toggle('projects'),
                                  actions: [
                                    _SectionAction(
                                      icon: Icons.inventory_2_outlined,
                                      tooltip: 'پروژه‌های بایگانی‌شده',
                                      onPressed: onOpenArchived,
                                    ),
                                    _SectionAction(
                                      tooltip: 'پروژهٔ تازه',
                                      onPressed: () => showProjectEditor(
                                        context,
                                        controller: controller,
                                        onCreated: onSelect,
                                      ),
                                    ),
                                  ],
                                ),
                                if (open('projects'))
                                  for (final node in tree)
                                    _ProjectTile(
                                      key: ValueKey('tree-${node.project.id}'),
                                      project: node.project,
                                      depth: node.depth,
                                      selected: node.project.id == selectedId,
                                      onTap: () => onSelect(node.project),
                                      controller: controller,
                                    ),
                                if (filters case final filters?)
                                  ...() {
                                    final saved = filters.filters;
                                    return <Widget>[
                                      _SectionTitle(
                                        'فیلترها',
                                        open: open('filters'),
                                        onToggle: () => toggle('filters'),
                                        actions: [
                                          if (onNewFilter != null)
                                            _SectionAction(
                                              tooltip: 'فیلتر تازه',
                                              onPressed: onNewFilter!,
                                            ),
                                        ],
                                      ),
                                      if (open('filters'))
                                        for (final filter in saved)
                                          SidebarRow(
                                            key: ValueKey(
                                              'filter-${filter.id}',
                                            ),
                                            selected: false,
                                            child: ListTile(
                                              leading: Icon(
                                                Icons.filter_alt_outlined,
                                                color: filterSwatch(
                                                  filter.color,
                                                ),
                                              ),
                                              title: Text(
                                                filter.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              onTap: () =>
                                                  onSelectFilter?.call(filter),
                                            ),
                                          ),
                                    ];
                                  }(),
                                if (labels case final labels?) ...[
                                  _SectionTitle(
                                    'برچسب‌ها',
                                    open: open('labels'),
                                    onToggle: () => toggle('labels'),
                                    actions: [
                                      _SectionAction(
                                        tooltip: 'برچسب تازه',
                                        onPressed: () async {
                                          final created = await showLabelEditor(
                                            context,
                                            controller: labels,
                                          );
                                          if (created != null) {
                                            onSelectLabel?.call(created);
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                  if (open('labels'))
                                    for (final label in labels.labels)
                                      _LabelTile(
                                        key: ValueKey('label-${label.id}'),
                                        label: label,
                                        controller: labels,
                                        selected: label.id == selectedLabelId,
                                        onTap: () => onSelectLabel?.call(label),
                                      ),
                                ],
                              ]
                              .map(
                                (row) => Material(
                                  type: MaterialType.transparency,
                                  child: row,
                                ),
                              )
                              .toList(),
                    ),
                  ),
                  if (account != null)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(top: Soft.hairline(context)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Space.md,
                          Space.sm,
                          Space.md,
                          Space.sm,
                        ),
                        child: account,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Keeps which of the sidebar's groups are folded away while it lives.
class _Folding extends StatefulWidget {
  const _Folding({required this.builder});

  final Widget Function(
    BuildContext context,
    bool Function(String group) open,
    void Function(String group) toggle,
  )
  builder;

  @override
  State<_Folding> createState() => _FoldingState();
}

class _FoldingState extends State<_Folding> {
  final _folded = <String>{};

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    (group) => !_folded.contains(group),
    (group) => setState(() {
      if (!_folded.remove(group)) _folded.add(group);
    }),
  );
}

/// The sidebar's one row style: an 18 icon, a medium title and a quiet
/// count; 36 high where a pointer is used and 48 on touch.
class SidebarTheme extends StatelessWidget {
  const SidebarTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTileTheme(
      data: ListTileThemeData(
        dense: true,
        minTileHeight: 48,
        minLeadingWidth: 18,
        minVerticalPadding: 0,
        visualDensity: VisualDensity.compact,
        horizontalTitleGap: Space.md,
        contentPadding: const EdgeInsetsDirectional.only(
          start: Space.md,
          end: Space.xs,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SidebarRow.radius),
        ),
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        selectedColor: scheme.primary,
        selectedTileColor: Colors.transparent,
        titleTextStyle: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w500,
        ),
        leadingAndTrailingTextStyle: theme.textTheme.labelMedium,
      ),
      child: IconTheme.merge(data: const IconThemeData(size: 18), child: child),
    );
  }
}

/// A sidebar row; the open one sits on a soft tint of the accent.
class SidebarRow extends StatelessWidget {
  const SidebarRow({super.key, required this.selected, required this.child});

  /// The corner of every row and of the open row's pill.
  static const radius = 12.0;

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final row = Material(type: MaterialType.transparency, child: child);
    if (!selected) return row;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: SoftWell(radius: radius, padding: EdgeInsets.zero, child: row),
    );
  }
}

/// A muted count at a row's end; nothing when there is none.
class SidebarCount extends StatelessWidget {
  const SidebarCount(this.count, {super.key});

  final int? count;

  @override
  Widget build(BuildContext context) {
    final count = this.count;
    if (count == null || count <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: Space.sm),
      child: Semantics(
        label: '${persianDigits(count)} کار',
        excludeSemantics: true,
        child: Text(
          persianDigits(count),
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// A quiet button beside a section's name, such as add.
class _SectionAction extends StatelessWidget {
  const _SectionAction({
    required this.tooltip,
    required this.onPressed,
    this.icon = Icons.add,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SoftTile(
      radius: 12,
      depth: 2,
      padding: EdgeInsets.zero,
      child: PressDepth(
        child: IconButton(
          tooltip: tooltip,
          iconSize: 18,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          padding: EdgeInsets.zero,
          icon: Icon(icon),
          onPressed: onPressed,
        ),
      ),
    );
  }
}

enum _LabelAction { edit, favorite, delete }

class _LabelTile extends StatefulWidget {
  const _LabelTile({
    super.key,
    required this.label,
    required this.controller,
    required this.selected,
    required this.onTap,
  });

  final Label label;
  final LabelsController controller;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_LabelTile> createState() => _LabelTileState();
}

class _LabelTileState extends State<_LabelTile> {
  final _menu = GlobalKey<PopupMenuButtonState<_LabelAction>>();

  Label get label => widget.label;
  LabelsController get controller => widget.controller;
  bool get selected => widget.selected;
  VoidCallback get onTap => widget.onTap;

  Future<void> _run(BuildContext context, _LabelAction action) async {
    try {
      switch (action) {
        case _LabelAction.edit:
          await showLabelEditor(context, controller: controller, label: label);
        case _LabelAction.favorite:
          await controller.update(
            label,
            LabelDraft(isFavorite: !label.isFavorite),
          );
        case _LabelAction.delete:
          if (await confirmLabelDelete(context, label)) {
            await controller.delete(label);
          }
      }
    } catch (error) {
      if (context.mounted) showProjectError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SidebarRow(
      selected: selected,
      child: HoverRegion(
        child: ListTile(
          selected: selected,
          onTap: onTap,
          onLongPress: () => _menu.currentState?.showButtonMenu(),
          leading: Icon(Icons.sell_outlined, size: 18, color: label.swatch),
          title: Text(label.tag, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: HoverSwap(
            idle: SidebarCount(label.openTaskCount),
            active: PopupMenuButton<_LabelAction>(
              key: _menu,
              tooltip: 'گزینه‌های برچسب',
              onSelected: (action) => _run(context, action),
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: _LabelAction.edit,
                  child: Text('ویرایش'),
                ),
                PopupMenuItem(
                  value: _LabelAction.favorite,
                  child: Text(
                    label.isFavorite
                        ? 'حذف از علاقه‌مندی‌ها'
                        : 'افزودن به علاقه‌مندی‌ها',
                  ),
                ),
                const PopupMenuItem(
                  value: _LabelAction.delete,
                  child: Text('حذف'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A group's name: small and muted, closer to its rows than to the
/// group above.
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(
    this.title, {
    this.actions = const [],
    this.open = true,
    this.onToggle,
  });

  final String title;
  final List<Widget> actions;

  /// Whether the group's rows show; with [onToggle] the name folds them.
  final bool open;
  final VoidCallback? onToggle;

  Widget _foldable(BuildContext context, ThemeData theme) {
    final muted = theme.colorScheme.onSurfaceVariant;
    final name = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelMedium?.copyWith(
        color: muted,
        fontWeight: FontWeight.w600,
      ),
    );
    final onToggle = this.onToggle;
    if (onToggle == null) return name;
    return Semantics(
      expanded: open,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: Space.xs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: name),
              const SizedBox(width: 2),
              AnimatedRotation(
                turns: open
                    ? 0
                    : (Directionality.of(context) == TextDirection.rtl
                          ? 0.25
                          : -0.25),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                child: Icon(Icons.expand_more, size: 16, color: muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        Space.md,
        Space.lg,
        Space.xs,
        Space.xs,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: actions.isEmpty ? 32 : 48),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: _foldable(context, theme),
              ),
            ),
            for (final (index, action) in actions.indexed) ...[
              SizedBox(width: index == 0 ? Space.sm : Space.xs),
              action,
            ],
          ],
        ),
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(
        Icons.cloud_off_outlined,
        color: Theme.of(context).colorScheme.error,
      ),
      title: const Text('پروژه‌ها بارگذاری نشدند'),
      trailing: TextButton(
        onPressed: onRetry,
        child: const Text('تلاش دوباره'),
      ),
    );
  }
}

enum _ProjectAction {
  edit,
  favorite,
  addChild,
  moveUp,
  moveDown,
  archive,
  delete,
}

class _ProjectTile extends StatefulWidget {
  const _ProjectTile({
    super.key,
    required this.project,
    required this.selected,
    required this.onTap,
    required this.controller,
    this.depth = 0,
    this.icon,
  });

  final Project project;
  final bool selected;
  final VoidCallback onTap;
  final ProjectsController controller;
  final int depth;
  final IconData? icon;

  @override
  State<_ProjectTile> createState() => _ProjectTileState();
}

class _ProjectTileState extends State<_ProjectTile> {
  final _menu = GlobalKey<PopupMenuButtonState<_ProjectAction>>();

  Project get project => widget.project;
  bool get selected => widget.selected;
  VoidCallback get onTap => widget.onTap;
  ProjectsController get controller => widget.controller;
  int get depth => widget.depth;
  IconData? get icon => widget.icon;

  Future<void> _run(BuildContext context, _ProjectAction action) async {
    try {
      switch (action) {
        case _ProjectAction.edit:
          await showProjectEditor(
            context,
            controller: controller,
            project: project,
          );
        case _ProjectAction.favorite:
          await controller.setFavorite(project, !project.isFavorite);
        case _ProjectAction.addChild:
          await showProjectEditor(
            context,
            controller: controller,
            parent: project,
          );
        case _ProjectAction.moveUp:
        case _ProjectAction.moveDown:
          final siblings = controller.siblingsOf(project);
          final index = siblings.indexWhere((p) => p.id == project.id);
          await controller.reorder(
            project,
            action == _ProjectAction.moveUp ? index - 1 : index + 1,
          );
        case _ProjectAction.archive:
          await controller.archive(project);
          if (context.mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text('«${project.displayName}» بایگانی شد.'),
                action: SnackBarAction(
                  label: 'برگرداندن',
                  onPressed: () => controller.unarchive(project),
                ),
              ),
            );
          }
        case _ProjectAction.delete:
          if (await confirmProjectDelete(context, project)) {
            await controller.delete(project);
          }
      }
    } catch (error) {
      if (context.mounted) showProjectError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final siblings = project.isInbox
        ? const <Project>[]
        : controller.siblingsOf(project);
    final index = siblings.indexWhere((p) => p.id == project.id);
    return SidebarRow(
      selected: selected,
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: 16.0 * depth),
        child: HoverRegion(
          child: ListTile(
            selected: selected,
            onTap: onTap,
            onLongPress: () => _menu.currentState?.showButtonMenu(),
            leading: icon != null
                ? Icon(icon)
                : project.isFolder
                ? Icon(Icons.folder_outlined, size: 18, color: project.swatch)
                : Icon(Icons.circle, size: 10, color: project.swatch),
            title: Text(
              project.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: HoverSwap(
              idle: SidebarCount(project.openTasks),
              active: PopupMenuButton<_ProjectAction>(
                key: _menu,
                tooltip: 'گزینه‌های پروژه',
                onSelected: (action) => _run(context, action),
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: _ProjectAction.edit,
                    child: Text('ویرایش'),
                  ),
                  PopupMenuItem(
                    value: _ProjectAction.favorite,
                    child: Text(
                      project.isFavorite
                          ? 'حذف از علاقه‌مندی‌ها'
                          : 'افزودن به علاقه‌مندی‌ها',
                    ),
                  ),
                  if (!project.isInbox) ...[
                    PopupMenuItem(
                      value: _ProjectAction.addChild,
                      child: Text(
                        project.isFolder
                            ? 'افزودن پروژه به پوشه'
                            : 'افزودن زیرپروژه',
                      ),
                    ),
                    if (index > 0)
                      const PopupMenuItem(
                        value: _ProjectAction.moveUp,
                        child: Text('انتقال به بالا'),
                      ),
                    if (index >= 0 && index < siblings.length - 1)
                      const PopupMenuItem(
                        value: _ProjectAction.moveDown,
                        child: Text('انتقال به پایین'),
                      ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: _ProjectAction.archive,
                      child: Text('بایگانی'),
                    ),
                    const PopupMenuItem(
                      value: _ProjectAction.delete,
                      child: Text('حذف'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks before deleting a project with everything in it.
Future<bool> confirmProjectDelete(BuildContext context, Project project) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('حذف «${project.displayName}»؟'),
      content: const Text(
        'کارهای این پروژه هم حذف می‌شوند و برگرداندنشان ممکن نیست؛ '
        'زیرپروژه‌هایش به سطح اول می‌روند. اگر فقط نمی‌خواهید ببینیدش، '
        'بایگانی‌اش کنید.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('انصراف'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('حذف'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
