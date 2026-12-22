import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:menwaal/app/palette.dart';
import 'package:menwaal/app/press_depth.dart';

/// The soft surfaces of the main destinations: tiles that rise off the
/// ground and wells sunk into it. Each also carries a hairline, so an edge
/// never depends on a shadow alone.
abstract final class Soft {
  static const tileRadius = 22.0;
  static const controlRadius = 12.0;
  static const iconButtonStyle = ButtonStyle(
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(controlRadius)),
      ),
    ),
  );

  /// The ground the main destinations are painted on.
  static Color ground(BuildContext context) =>
      MenvalPaletteColors.of(context).softGround;

  static BoxDecoration workspaceGround(BuildContext context) {
    final colors = MenvalPaletteColors.of(context);
    return BoxDecoration(
      color: colors.softGround,
      image:
          colors == MenvalPalette.stone.dark ||
              colors == MenvalPalette.graphite.dark
          ? const DecorationImage(
              image: AssetImage('assets/textures/concrete-grain.png'),
              repeat: ImageRepeat.repeat,
              filterQuality: FilterQuality.none,
            )
          : null,
    );
  }

  static Color surface(BuildContext context) =>
      MenvalPaletteColors.of(context).surface;

  static Color inset(BuildContext context) =>
      Theme.of(context).colorScheme.primaryContainer;

  static List<BoxShadow> raised(BuildContext context, {double depth = 5}) {
    final p = MenvalPaletteColors.of(context);
    return [
      BoxShadow(
        color: p.softShade,
        offset: Offset(depth, depth + 1),
        blurRadius: depth * 2.4,
      ),
      BoxShadow(
        color: p.softLight,
        offset: Offset(-depth, -depth),
        blurRadius: depth * 2.4,
      ),
    ];
  }

  /// Background for a scrolling well.
  static BoxDecoration wellDecoration(BuildContext context, double radius) {
    return BoxDecoration(
      color: inset(context),
      borderRadius: BorderRadius.circular(radius),
      border: Border.fromBorderSide(hairline(context)),
    );
  }

  static BorderSide hairline(BuildContext context) => BorderSide(
    color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6),
  );
}

/// A scrolling well that preserves the child sliver's lazy layout.
class SoftSliverWell extends StatelessWidget {
  const SoftSliverWell({
    super.key,
    required this.sliver,
    this.radius = Soft.tileRadius,
  });

  final Widget sliver;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return DecoratedSliver(
      decoration: _SliverWellDecoration(
        background: Soft.wellDecoration(context, radius),
        palette: MenvalPaletteColors.of(context),
      ),
      sliver: sliver,
    );
  }
}

/// Paint inset lighting along the edges of the scrolling history well.
class _SliverWellDecoration extends Decoration {
  const _SliverWellDecoration({
    required this.background,
    required this.palette,
  });

  final BoxDecoration background;
  final MenvalColors palette;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _SliverWellPainter(this);
}

class _SliverWellPainter extends BoxPainter {
  _SliverWellPainter(this.decoration)
    : _background = decoration.background.createBoxPainter();

  final _SliverWellDecoration decoration;
  final BoxPainter _background;

  @override
  void dispose() {
    _background.dispose();
    super.dispose();
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null || size.isEmpty) return;
    final rect = offset & size;
    final shape = decoration.background.borderRadius!
        .resolve(configuration.textDirection)
        .toRRect(rect);
    final depth = math.min(9.0, math.min(size.width, size.height) / 2);
    final palette = decoration.palette;
    _background.paint(canvas, offset, configuration);
    canvas.save();
    canvas.clipRRect(shape);

    // Keep shader work at the rim. A blurred cutout scales with the whole
    // sliver and is rebuilt while the viewport scrolls.
    void edge(Rect strip, Alignment from, Alignment to, Color color) {
      final shader = LinearGradient(
        begin: from,
        end: to,
        colors: [color, color.withValues(alpha: 0)],
      ).createShader(strip);
      canvas.drawRect(strip, Paint()..shader = shader);
    }

    edge(
      Rect.fromLTWH(rect.left, rect.top, rect.width, depth),
      Alignment.topCenter,
      Alignment.bottomCenter,
      palette.softShade,
    );
    edge(
      Rect.fromLTWH(rect.left, rect.top, depth, rect.height),
      Alignment.centerLeft,
      Alignment.centerRight,
      palette.softShade,
    );
    edge(
      Rect.fromLTWH(rect.left, rect.bottom - depth, rect.width, depth),
      Alignment.bottomCenter,
      Alignment.topCenter,
      palette.softLight,
    );
    edge(
      Rect.fromLTWH(rect.right - depth, rect.top, depth, rect.height),
      Alignment.centerRight,
      Alignment.centerLeft,
      palette.softLight,
    );
    canvas.restore();
  }
}

/// A raised tile on the soft ground; tappable when [onTap] is set.
class SoftTile extends StatelessWidget {
  const SoftTile({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = Soft.tileRadius,
    this.color,
    this.onTap,
    this.depth = 5,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// How far the tile stands off the ground; small buttons stand lower.
  final double depth;

  /// Fills the tile, as for an active button; the ground otherwise.
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: color == null
          ? BorderSide(color: MenvalPaletteColors.of(context).softLight)
          : BorderSide.none,
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        color: color ?? Soft.surface(context),
        shadows: Soft.raised(context, depth: depth),
      ),
      child: Material(
        type: MaterialType.transparency,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: PressDepth(
          enabled: onTap != null,
          borderRadius: BorderRadius.circular(radius),
          child: InkWell(
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// A well sunk into the soft ground, holding a list or a dial.
class SoftWell extends StatelessWidget {
  const SoftWell({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(vertical: 4),
    this.radius = Soft.tileRadius,
    this.circle = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Round instead of rounded-rectangular, as for the focus dial.
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final p = MenvalPaletteColors.of(context);
    return CustomPaint(
      foregroundPainter: MenvalInsetPainter(
        light: p.softLight,
        shade: p.softShade,
        borderRadius: BorderRadius.circular(radius),
        circle: circle,
        edge: Soft.hairline(context).color,
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(
          shape: circle
              ? const CircleBorder()
              : RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radius),
                ),
        ),
        // A Material, so rows inside keep their ink and selection.
        child: Material(
          color: Soft.inset(context),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}
