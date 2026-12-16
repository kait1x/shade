import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';

import 'shade_logo.dart';
import 'shade_motion.dart';

/// Both clients show these honest, non-interactive states until the services
/// exist. Only the little illustration paints during the one-shot entrance.
class ShadeComingSoon extends StatelessWidget {
  const ShadeComingSoon.search({super.key}) : _search = true;
  const ShadeComingSoon.events({super.key}) : _search = false;

  final bool _search;
  String get subtitle => _search
      ? 'Глобальный поиск в разработке'
      : 'Социальные события в разработке';

  @override
  Widget build(BuildContext context) {
    final ink = context.shadeColor(ShadeColors.textPrimary);
    final canvas = context.shadeColor(ShadeColors.black);
    final light = Theme.of(context).brightness == Brightness.light;
    Widget art(double value) => CustomPaint(
          key: const Key('shade-discovery-art'),
          size: const Size(240, 176),
          painter: _DiscoveryArt(_search, light, ink, canvas, value),
        );

    return ColoredBox(
      color: canvas,
      child: SafeArea(
        child: CustomScrollView(
          primary: false,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                child: Semantics(
                  header: true,
                  child: Text(
                    _search ? 'Поиск' : 'События',
                    style: TextStyle(
                      color: ink,
                      fontSize: 25,
                      height: 1.12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.55,
                    ),
                  ),
                ),
              ),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 52),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExcludeSemantics(
                        child: RepaintBoundary(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: MediaQuery.disableAnimationsOf(context)
                                ? art(1)
                                : TweenAnimationBuilder<double>(
                                    key: ValueKey(_search),
                                    duration:
                                        ShadeMotion.duration(context, 430),
                                    tween: Tween(begin: 0, end: 1),
                                    builder: (_, value, __) => art(value),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Скоро',
                          style: TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 26,
                              letterSpacing: -.6)),
                      const SizedBox(height: 6),
                      Text(subtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color:
                                  context.shadeColor(ShadeColors.textSecondary),
                              height: 1.4,
                              fontSize: 15)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiscoveryArt extends CustomPainter {
  const _DiscoveryArt(this.search, this.light, this.ink, this.surface, this.t);

  final bool search, light;
  final Color ink, surface;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final reveal = Curves.easeOutCubic.transform(t);
    final remaining = 1 - reveal;
    final center = size.center(Offset.zero);
    canvas.drawCircle(
        center,
        88,
        Paint()
          ..shader = RadialGradient(colors: [
            ink.withValues(alpha: .1),
            ink.withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(center: center, radius: 88)));
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1
      ..color = ink.withValues(alpha: .14);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate((search ? -.28 : .23) - .22 * remaining);
    canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 209, height: 99), stroke);
    canvas.restore();

    for (final (x, y, radius) in [
      (53.0, 49.0, 7.0),
      (181.0, 34.0, 4.0),
      (43.0, 130.0, 3.0)
    ]) {
      final r = radius * reveal;
      final sparkle = Path()
        ..moveTo(x, y - r)
        ..quadraticBezierTo(x, y, x + r, y)
        ..quadraticBezierTo(x, y, x, y + r)
        ..quadraticBezierTo(x, y, x - r, y)
        ..quadraticBezierTo(x, y, x, y - r);
      canvas.drawPath(sparkle, Paint()..color = ink.withValues(alpha: .76));
    }

    canvas.save();
    canvas.translate(104, 81 + 11 * remaining);
    canvas.rotate(-.1 + .21 * remaining);
    canvas.translate(-74, -74);
    ShadeGhostPainter(dark: light).paint(canvas, const Size.square(148));
    canvas.restore();

    // A lens sweeps into focus, or the bell rings once and comes to rest.
    canvas.save();
    canvas.translate(156 - (search ? 30 : 0) * remaining, 108 + 9 * remaining);
    canvas.rotate(search
        ? -.2 * remaining
        : .16 + .43 * math.sin(t * 3 * math.pi) * (1 - t));
    stroke
      ..color = ink
      ..strokeWidth = 3.5;
    final fill = Paint()
      ..color = Color.alphaBlend(ink.withValues(alpha: .12), surface);
    if (search) {
      canvas.drawLine(
          const Offset(18, 18), const Offset(36, 36), stroke..strokeWidth = 8);
      canvas.drawCircle(Offset.zero, 25, fill);
      canvas.drawCircle(Offset.zero, 25, stroke..strokeWidth = 4);
      canvas.drawArc(const Rect.fromLTWH(-17, -17, 34, 34), math.pi + .3, 1,
          false, stroke..strokeWidth = 2.5);
    } else {
      final bell = Path()
        ..moveTo(-21, 17)
        ..quadraticBezierTo(-26, 17, -22, 11)
        ..cubicTo(-13, 1, -24, -23, 0, -23)
        ..cubicTo(24, -23, 13, 1, 22, 11)
        ..quadraticBezierTo(26, 17, 21, 17)
        ..close();
      canvas.drawCircle(const Offset(0, -23), 5, Paint()..color = ink);
      canvas.drawPath(bell, fill);
      canvas.drawPath(bell, stroke);
      canvas.drawArc(const Rect.fromLTWH(-7, 11, 14, 14), .48, math.pi - .96,
          false, stroke);
      for (final x in [-1.0, 1.0]) {
        canvas.drawLine(Offset(x * 25, -13), Offset(x * 32, -19),
            stroke..strokeWidth = 2.5);
        canvas.drawLine(Offset(x * 27, -4), Offset(x * 37, -5), stroke);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DiscoveryArt old) =>
      old.search != search ||
      old.light != light ||
      old.ink != ink ||
      old.surface != surface ||
      old.t != t;
}
