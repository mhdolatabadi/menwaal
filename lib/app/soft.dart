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

  /// Background for a scrolling well. The inset lighting paints above rows.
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
    final colors = MenvalPaletteColors.of(context);
    return DecoratedSliver(
      decoration: Soft.wellDecoration(context, radius),
      sliver: DecoratedSliver(
        position: DecorationPosition.foreground,
        decoration: _InsetDecoration(
          MenvalInsetPainter(
            light: colors.softLight,
            shade: colors.softShade,
            borderRadius: BorderRadius.circular(radius),
            depth: 5,
            blur: 5,
          ),
        ),
        sliver: sliver,
      ),
    );
  }
}

class _InsetDecoration extends Decoration {
  const _InsetDecoration(this.painter);

  final MenvalInsetPainter painter;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _InsetBoxPainter(painter);
}

class _InsetBoxPainter extends BoxPainter {
  _InsetBoxPainter(this.painter);

  final MenvalInsetPainter painter;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    painter.paint(canvas, configuration.size!);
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
