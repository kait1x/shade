import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_motion.dart';

class ShadeTabDock extends StatelessWidget {
  const ShadeTabDock({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const _destinations = [
    (Icons.dynamic_feed_outlined, 'Лента'),
    (Icons.search_rounded, 'Поиск'),
    (Icons.chat_bubble_outline_rounded, 'Чаты'),
    (Icons.notifications_none_rounded, 'События'),
    (Icons.person_outline_rounded, 'Профиль'),
  ];

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    const capsule = BorderRadius.all(Radius.circular(99));
    final highContrast = MediaQuery.highContrastOf(context);
    final duration = ShadeMotion.duration(context, 220);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 436),
          child: ClipRRect(
            borderRadius: capsule,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              enabled: !MediaQuery.disableAnimationsOf(context) && !highContrast,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color:
                      light ? const Color(0xE8F0F1F3) : const Color(0xCA242427),
                  borderRadius: capsule,
                  border: Border.all(
                    color: light
                        ? Color(highContrast ? 0x66000000 : 0x15000000)
                        : Color(highContrast ? 0x75FFFFFF : 0x0DFFFFFF),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Stack(children: [
                    Positioned.fill(
                      child: AnimatedAlign(
                        key: const ValueKey('shade-dock-selection'),
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        alignment: AlignmentDirectional(
                          2 * selectedIndex / (_destinations.length - 1) - 1,
                          0,
                        ),
                        child: FractionallySizedBox(
                          widthFactor: 1 / _destinations.length,
                          heightFactor: 1,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 2, vertical: 1),
                            child: DecoratedBox(
                              key: const ValueKey('shade-dock-pill'),
                              decoration: BoxDecoration(
                                color: light
                                    ? const Color(0x17000000)
                                    : const Color(0x19FFFFFF),
                                borderRadius: capsule,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Material(
                      type: MaterialType.transparency,
                      child: Row(children: [
                        for (var index = 0;
                            index < _destinations.length;
                            index++)
                          Expanded(child: _tile(context, index)),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, int index) {
    final (icon, label) = _destinations[index];
    final selected = selectedIndex == index;
    final color = selected
        ? context.shadeColor(ShadeColors.textPrimary)
        : context.shadeColor(ShadeColors.textSecondary);
    final radius = BorderRadius.circular(99);
    final duration = ShadeMotion.duration(context, 180);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          borderRadius: radius,
          onTap: () {
            if (selected) return;
            ShadeMotion.selection(context);
            onSelected(index);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
              child: TweenAnimationBuilder<Color?>(
                duration: duration,
                tween: ColorTween(end: color),
                builder: (context, tint, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedScale(
                      scale: selected ? 1.05 : .96,
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: Icon(icon, size: 22, color: tint),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label,
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: 11,
                              height: 1.12,
                              fontWeight: FontWeight.w600,
                              color: tint)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
