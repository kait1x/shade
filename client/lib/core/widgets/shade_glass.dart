import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/shade_theme.dart';
import 'shade_motion.dart';

/// The graphite tint and rim establish depth even over pure OLED black.
abstract final class ShadeGlass {
  static const rim = Color(0x28FFFFFF);
  static const focusedRim = Color(0x55FFFFFF);

  static BoxDecoration graphite(BorderRadius radius,
          {Color border = rim, bool light = false, bool frosted = true}) =>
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
                    color: Color(0x3D000000),
                    blurRadius: 22,
                    offset: Offset(0, 7))
              ],
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .28, 1],
          colors: light
              ? const [Color(0xEBFFFFFF), Color(0xD9F9FAFC), Color(0xE0EFF1F4)]
              : frosted
                  ? const [
                      Color(0x72393B42),
                      Color(0x7814161D),
                      Color(0x94101216)
                    ]
                  : const [
                      Color(0x72353840),
                      Color(0x7B1C1D22),
                      Color(0x8B131419)
                    ],
        ),
      );

  static Future<T?> showSheet<T>(
    BuildContext context, {
    required WidgetBuilder builder,
  }) =>
      showModalBottomSheet<T>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: false,
        backgroundColor: Colors.transparent,
        barrierColor: const Color(0x54000000),
        constraints: const BoxConstraints(maxWidth: 560),
        sheetAnimationStyle: ShadeMotion.sheet(context),
        builder: (context) => ShadeFrosted(
          blur: true,
          radius: 24,
          child: SafeArea(
            top: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.shadeColor(ShadeColors.textMuted),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: const SizedBox(width: 30, height: 3),
                ),
              ),
              Flexible(child: builder(context)),
            ]),
          ),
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
    final light = Theme.of(context).brightness == Brightness.light;
    final decoration =
        ShadeGlass.graphite(corners, light: light, frosted: blur);
    final surface = DecoratedBox(
      decoration: decoration.copyWith(boxShadow: const []),
      child: Stack(fit: StackFit.passthrough, children: [
        if (blur && !light)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: corners,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: [0, .29, 1],
                    colors: [
                      Color(0x16E4E9F8),
                      Colors.transparent,
                      Color(0x08151923)
                    ],
                  ),
                ),
              ),
            ),
          ),
        child,
      ]),
    );
    return DecoratedBox(
      decoration:
          BoxDecoration(borderRadius: corners, boxShadow: decoration.boxShadow),
      child: !blur
          ? surface
          : ClipRRect(
              borderRadius: corners,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 17, sigmaY: 17),
                child: surface,
              ),
            ),
    );
  }
}
