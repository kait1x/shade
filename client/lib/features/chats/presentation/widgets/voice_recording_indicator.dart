import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:shade/core/widgets/shade_motion.dart';

/// A clock and time-limit track, not a simulated microphone level.
class VoiceRecordingIndicator extends StatelessWidget {
  const VoiceRecordingIndicator({
    super.key,
    required this.elapsed,
    required this.active,
  });

  final Duration elapsed;
  final bool active;
  static const limit = Duration(minutes: 1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final seconds = elapsed.inSeconds.clamp(0, limit.inSeconds);
    final value = (elapsed.inMilliseconds / limit.inMilliseconds)
        .clamp(0.0, 1.0)
        .toDouble();
    final duration = ShadeMotion.duration(context, 180);
    final label = !active
        ? (elapsed > Duration.zero ? 'Длительность записи' : 'Лимит записи')
        : 'Идёт запись';
    final clock =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')} / 1:00';
    final foreground = active ? colors.error : colors.onSurfaceVariant;
    Widget track(double progress) => LinearProgressIndicator(
      value: progress,
      minHeight: 3,
      borderRadius: BorderRadius.circular(9),
      color: foreground,
      backgroundColor: colors.outlineVariant.withValues(alpha: .6),
    );

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: colors.surfaceContainerHigh,
        border: Border.all(
          color: active
              ? colors.error.withValues(alpha: .28)
              : colors.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: duration,
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: foreground,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(label, style: theme.textTheme.labelLarge),
                    ),
                  ),
                ],
              ),
              Text(
                clock,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: duration == Duration.zero
                ? track(value)
                : TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: value),
                    duration: duration,
                    curve: Curves.linear,
                    builder: (_, progress, __) => track(progress),
                  ),
          ),
        ],
      ),
    );
  }
}
