import 'package:flutter/material.dart';
import 'package:menwaal/app/soft.dart';

/// The simple checkmark beside «منوال» in the header.
class MenvalMark extends StatelessWidget {
  const MenvalMark({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _MenvalMarkPainter(
          Theme.of(context).brightness == Brightness.dark
              ? Theme.of(context).colorScheme.onSurface
              : Colors.black,
        ),
      ),
    ),
  );
}

class _MenvalMarkPainter extends CustomPainter {
  const _MenvalMarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 292;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 48 * scale
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(42 * scale, 150 * scale)
      ..lineTo(114 * scale, 222 * scale)
      ..lineTo(250 * scale, 70 * scale);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _MenvalMarkPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// A raised soft tile with a hairline edge: the one container on the
/// soft ground (see soft.dart).
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = Soft.tileRadius,
    this.color,
    this.borderColor,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Color? borderColor;
  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: borderColor == null
          ? Soft.hairline(context)
          : BorderSide(color: borderColor!),
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        color: color ?? Soft.ground(context),
        shadows: Soft.raised(context, depth: 4),
      ),
      child: Material(
        type: MaterialType.transparency,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
