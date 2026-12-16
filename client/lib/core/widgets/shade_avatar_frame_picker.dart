import 'package:flutter/material.dart';

import 'avatar_frame.dart';
import 'shade_motion.dart';

/// Both clients use the same catalog and actual avatar renderer in previews.
class ShadeAvatarFramePicker extends StatelessWidget {
  const ShadeAvatarFramePicker({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.preview,
  });

  final AvatarFrame selected;
  final ValueChanged<AvatarFrame>? onSelected;
  final Widget Function(AvatarFrame frame, double size) preview;

  static const _y2k = [
    AvatarFrame.mercuryFang,
    AvatarFrame.lockCircuit,
    AvatarFrame.spectralOrbit,
    AvatarFrame.razorRelay,
  ];
  static String label(AvatarFrame frame) => switch (frame) {
        AvatarFrame.none => 'Без рамки',
        AvatarFrame.minimal ||
        AvatarFrame.silver ||
        AvatarFrame.graphite =>
          'Текущая рамка',
        AvatarFrame.mercuryFang => 'Mercury Fang',
        AvatarFrame.lockCircuit => 'Lock Circuit',
        AvatarFrame.spectralOrbit => 'Spectral Orbit',
        AvatarFrame.razorRelay => 'Razor Relay',
      };

  @override
  Widget build(BuildContext context) {
    // The full-screen cropper is always black, even with a light app theme.
    final canvas = Scaffold.maybeOf(context)?.widget.backgroundColor ??
        Theme.of(context).scaffoldBackgroundColor;
    final light =
        ThemeData.estimateBrightnessForColor(canvas) == Brightness.light;
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return LayoutBuilder(builder: (context, bounds) {
      final width = bounds.maxWidth;
      // Keep the frame names readable at larger system font sizes.
      final columns = width >= 2 * 124 * scale + 8 ? 2 : 1;
      final tileWidth = (width - 8 * (columns - 1)) / columns;
      final short = MediaQuery.sizeOf(context).height < 700;
      final side = short || width < 300
          ? 52.0
          : width < 348
              ? 66.0
              : 78.0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Y2K',
                  style: TextStyle(
                    color: light
                        ? const Color(0xFF575B63)
                        : const Color(0xFFADB0B9),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              _option(context, AvatarFrame.none, 26, light),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final frame in _y2k)
                SizedBox(
                  width: tileWidth,
                  child: _option(context, frame, side, light),
                ),
            ],
          ),
        ],
      );
    });
  }

  Widget _option(
      BuildContext context, AvatarFrame frame, double side, bool light) {
    final active = selected == frame;
    final compact = side <= 52;
    final reset = frame == AvatarFrame.none;
    final ink = light ? const Color(0xFF202329) : const Color(0xFFF4F5F7);
    final muted = light ? const Color(0xFF4A4E56) : const Color(0xFFBFC2CA);
    final card = light ? const Color(0xFFF2F3F5) : const Color(0xFF1E1F23);
    final picked = light ? const Color(0xFFE7E9ED) : const Color(0xFF26282E);
    final radius = BorderRadius.circular(12);
    final onTap = onSelected == null
        ? null
        : () {
            if (active) return;
            ShadeMotion.selection(context);
            onSelected!(frame);
          };
    final image = SizedBox.square(dimension: side, child: preview(frame, side));
    final title = Text(
      label(frame),
      textAlign: TextAlign.center,
      style: TextStyle(
        color: active ? ink : muted,
        fontSize: 13,
        height: 1.25,
        fontWeight: FontWeight.w500,
      ),
    );
    final check = DecoratedBox(
      decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Icon(Icons.check_rounded, size: 14, color: card),
      ),
    );
    return Semantics(
      button: true,
      selected: active,
      enabled: onTap != null,
      label: reset ? label(frame) : 'Рамка ${label(frame)}',
      onTap: onTap,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: MediaQuery.accessibleNavigationOf(context)
            ? Duration.zero
            : ShadeMotion.duration(context, 160),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: reset
              ? Colors.transparent
              : active
                  ? picked
                  : card,
          borderRadius: radius,
          border: Border.all(
            color: !reset && active ? muted : Colors.transparent,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: reset
                ? ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const SizedBox(width: 8),
                      image,
                      const SizedBox(width: 8),
                      Flexible(child: title),
                      const SizedBox(width: 8),
                      SizedBox.square(
                        dimension: 18,
                        child: active
                            ? check
                            : DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: muted.withValues(alpha: .55)),
                                  shape: BoxShape.circle,
                                ),
                              ),
                      ),
                      const SizedBox(width: 2),
                    ]),
                  )
                : Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      Padding(
                        padding: compact
                            ? const EdgeInsets.all(6)
                            : const EdgeInsets.fromLTRB(6, 12, 6, 11),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            image,
                            SizedBox(height: compact ? 4 : 6),
                            title
                          ],
                        ),
                      ),
                      if (active)
                        PositionedDirectional(top: 8, end: 8, child: check),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
