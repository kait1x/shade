import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';

import 'shade_logo.dart';

class ShadeComingSoon extends StatelessWidget {
  const ShadeComingSoon.search({super.key})
      : subtitle = 'Глобальный поиск в разработке';

  const ShadeComingSoon.events({super.key})
      : subtitle = 'Социальные события в разработке';

  final String subtitle;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: ShadeColors.black,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    image: true,
                    label: 'Призрак SHADE',
                    child: const SizedBox(
                      width: 250,
                      height: 153,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned.fill(
                              child: CustomPaint(painter: _Tapes())),
                          SizedBox.square(
                            dimension: 115,
                            child: CustomPaint(painter: ShadeGhostPainter()),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 17),
                  const Text('Скоро',
                      style: TextStyle(
                          color: ShadeColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 32)),
                  const SizedBox(height: 5),
                  Text(subtitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: ShadeColors.textSecondary, fontSize: 14)),
                ],
              ),
            ),
          ),
        ),
      );
}

class _Tapes extends CustomPainter {
  const _Tapes();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    for (final (angle, offset) in [
      (-math.pi / 12, 24.0),
      (math.pi / 12, -24.0)
    ]) {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2 + offset);
      canvas.rotate(angle);
      final half = size.width / 2 + 12;
      final strip = Rect.fromLTRB(-half, -9, half, 9);
      canvas.clipRect(strip);
      canvas.drawRect(strip, Paint()..color = const Color(0xFFF4C341));
      final ink = Paint()..color = ShadeColors.black;
      for (var x = -half - 12; x < half; x += 24) {
        canvas.drawPath(
          Path()
            ..moveTo(x, 9)
            ..lineTo(x + 10, 9)
            ..lineTo(x + 24, -9)
            ..lineTo(x + 14, -9)
            ..close(),
          ink,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Tapes oldDelegate) => false;
}
