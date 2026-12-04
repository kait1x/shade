import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// The graphite tint and rim establish depth even over pure OLED black.
abstract final class ShadeGlass {
  static const rim = Color(0x28FFFFFF);
  static const focusedRim = Color(0x55FFFFFF);

  static BoxDecoration graphite(BorderRadius radius,
          {Color border = rim, bool light = false}) =>
      BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: light
              ? (border == focusedRim
                  ? const Color(0xFF858E9B)
                  : const Color(0xFFD7DBE0))
              : border,
        ),
        boxShadow: light
            ? null
            : const [
                BoxShadow(
                    color: Color(0x5C000000),
                    blurRadius: 16,
                    offset: Offset(0, 5))
              ],
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: light
              ? const [Color(0xFFFFFFFF), Color(0xFFF0F2F4)]
              : const [Color(0xBE37373C), Color(0xD517171B)],
        ),
      );
}

/// Local frosting. Dense lists use the same material without extra blur layers.
class ShadeFrosted extends StatelessWidget {
  const ShadeFrosted(
      {super.key, required this.child, this.radius = 18, this.blur = false});
  final Widget child;
  final double radius;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    final decoration = ShadeGlass.graphite(corners,
        light: Theme.of(context).brightness == Brightness.light);
    final surface = DecoratedBox(decoration: decoration, child: child);
    if (!blur) return surface;
    return DecoratedBox(
      decoration:
          BoxDecoration(borderRadius: corners, boxShadow: decoration.boxShadow),
      child: ClipRRect(
        borderRadius: corners,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 13, sigmaY: 13),
          child: surface,
        ),
      ),
    );
  }
}
