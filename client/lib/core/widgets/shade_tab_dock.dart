import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_motion.dart';

import 'shade_glass.dart';

class ShadeTabDock extends StatelessWidget {
  const ShadeTabDock({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    this.filterBackdrop = true,
  });

  final int selectedIndex;
  final bool filterBackdrop;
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
    final accent = context.shadeColor(ShadeColors.textPrimary);
    final duration = ShadeMotion.duration(context, 220);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 436),
          child: ShadeFrosted(
            radius: 21,
            blur: true,
            filterBackdrop: filterBackdrop,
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
                            color: accent.withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(
                                color: accent.withValues(alpha: .24)),
                          ),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              height: 2,
                              width: 14,
                              margin: const EdgeInsets.only(bottom: 2),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: .68),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: Row(children: [
                    for (var index = 0; index < _destinations.length; index++)
                      Expanded(child: _tile(context, index)),
                  ]),
                ),
              ]),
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
    final radius = BorderRadius.circular(15);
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
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(3, 5, 3, 8),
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
                      child: Icon(icon, size: 20, color: tint),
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
