import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/shade_theme.dart';
import 'shade_motion.dart';

/// Graphite tint, reflected light and the silver edge of a glass surface.
abstract final class ShadeGlass {
  static const rim = Color(0x37DDE7F6);
  static const focusedRim = Color(0x77DFEAFA);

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
                    color: Color(0x51000000),
                    blurRadius: 20,
                    offset: Offset(0, 8))
              ],
        color: light
            ? const Color(0xDDF4F6F9)
            : frosted
                ? const Color(0x98282A30)
                : const Color(0x762B2D33),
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
              // Paint ListTile ink above the frosted decoration, not behind it.
              Flexible(
                child: Material(
                  type: MaterialType.transparency,
                  child: builder(context),
                ),
              ),
            ]),
          ),
        ),
      );
}

/// Local frosting. Dense lists use the same material without extra blur layers.
class ShadeFrosted extends StatelessWidget {
  const ShadeFrosted(
      {super.key,
      required this.child,
      this.radius = 18,
      this.blur = false,
      this.filterBackdrop = true,
      this.blendMode = BlendMode.srcOver});
  final Widget child;
  final double radius;
  final bool blur;
  final bool filterBackdrop;
  final BlendMode blendMode;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    final light = Theme.of(context).brightness == Brightness.light;
    final decoration =
        ShadeGlass.graphite(corners, light: light, frosted: blur);
    final surface = DecoratedBox(
      decoration: decoration.copyWith(boxShadow: const []),
      child: Stack(fit: StackFit.passthrough, children: [
        if (blur)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: corners,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: const [0, .32, 1],
                    colors: [
                      light ? const Color(0x50FFFFFF) : const Color(0x2FE4E9F8),
                      Colors.transparent,
                      const Color(0x10151923)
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
                enabled: filterBackdrop && !MediaQuery.disableAnimationsOf(context),
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                blendMode: blendMode,
                child: surface,
              ),
            ),
    );
  }
}
