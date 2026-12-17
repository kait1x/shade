import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_motion.dart';

import 'voice_hold_intent.dart';
import 'voice_waveform.dart';

String _clock(Duration duration, {bool tenths = false}) {
  final seconds = duration.inSeconds;
  final time = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  return tenths ? '$time,${duration.inMilliseconds ~/ 100 % 10}' : time;
}

const _digits = TextStyle(
  fontSize: 15,
  fontWeight: FontWeight.w600,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Shared presentation only. Capture and playback remain platform-owned.
class VoiceCaptureRail extends StatelessWidget {
  const VoiceCaptureRail({
    super.key,
    required this.elapsed,
    required this.locked,
    required this.onCancel,
    this.onStop,
    this.onSend,
    this.preview,
    this.status,
    this.error,
    this.drag = Offset.zero,
  });

  final Duration elapsed;
  final bool locked;
  final VoidCallback? onCancel;
  final VoidCallback? onStop;
  final VoidCallback? onSend;
  final Widget? preview;
  final String? status;
  final String? error;
  final Offset drag;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final recording = preview == null && status == null;
    final reviewing = preview != null && status == null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final slide = (drag.dx / -voiceCancelDistance).clamp(0.0, 1.0);
    final lift = (drag.dy / -voiceLockDistance).clamp(0.0, 1.0);
    final cancel = TextButton(
      onPressed: onCancel,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        foregroundColor: context.shadeAccent,
      ),
      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Отмена')),
    );
    final action = Material(
      color: colors.primary,
      shape: const CircleBorder(),
      child: SizedBox.square(
        dimension: reviewing ? 48 : 56,
        child: !locked && recording
            ? Icon(
                Icons.mic_rounded,
                key: const Key('voice-record-mic'),
                size: 28,
                color: colors.onPrimary,
              )
            : IconButton(
                tooltip: 'Отправить голосовое',
                onPressed: onSend,
                icon: const Icon(Icons.arrow_upward_rounded, size: 26),
                color: colors.onPrimary,
              ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(error!, style: TextStyle(color: colors.error)),
            ),
          ),
        Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              top: recording ? 3 : 0,
              bottom: recording ? 3 : 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: context.shadeColor(ShadeColors.surfaceCard),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: context.shadeColor(ShadeColors.greyBorder),
                  ),
                ),
              ),
            ),
            if (status != null)
              Row(
                children: [
                  const SizedBox(width: 14),
                  const SizedBox.square(
                    dimension: 16,
                    child: ShadeLoadingIndicator(),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(liveRegion: true, child: Text(status!)),
                  ),
                  if (onCancel != null)
                    IconButton(
                      tooltip: 'Отмена',
                      onPressed: onCancel,
                      icon: const Icon(Icons.close_rounded),
                    )
                  else
                    const SizedBox(width: 10, height: 48),
                ],
              )
            else if (reviewing)
              Row(
                children: [
                  IconButton(
                    tooltip: 'Удалить запись',
                    onPressed: onCancel,
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                  Expanded(child: preview!),
                  const SizedBox(width: 6),
                  action,
                ],
              )
            else
              Row(
                children: [
                  const SizedBox(width: 14),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.error,
                      boxShadow: [
                        BoxShadow(
                          color: colors.error.withValues(alpha: .14),
                          spreadRadius: reduced
                              ? 2
                              : 1 +
                                    (elapsed.inMilliseconds % 1000 - 500)
                                            .abs() /
                                        125,
                        ),
                      ],
                    ),
                    child: const SizedBox.square(dimension: 9),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    flex: 2,
                    fit: FlexFit.tight,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _clock(elapsed, tenths: true),
                          key: const Key('voice-record-clock'),
                          style: _digits.copyWith(color: colors.onSurface),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: locked
                        ? Center(child: cancel)
                        : Semantics(
                            label: 'Влево — отменить, вверх — закрепить, отпустить — отправить',
                            excludeSemantics: true,
                            child: Transform.translate(
                              offset: Offset(reduced ? 0 : -6 * slide, 0),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.chevron_left_rounded,
                                      color: colors.onSurfaceVariant,
                                    ),
                                    Text(
                                      'Влево — отмена',
                                      style: TextStyle(
                                        fontSize: 15,
                                        color: Color.lerp(
                                          colors.onSurfaceVariant,
                                          colors.error,
                                          slide,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 10),
                  _LockTarget(
                    locked: locked,
                    lift: lift,
                    onStop: onStop,
                    child: action,
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// Floats above the action without pushing messages or losing the stop hitbox.
class _LockTarget extends StatefulWidget {
  const _LockTarget({
    required this.locked,
    required this.lift,
    required this.onStop,
    required this.child,
  });
  final bool locked;
  final double lift;
  final VoidCallback? onStop;
  final Widget child;

  @override
  State<_LockTarget> createState() => _LockTargetState();
}

class _LockTargetState extends State<_LockTarget> {
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    overlayChildBuilder: (context, layout) {
      final anchor = MatrixUtils.transformPoint(
        layout.childPaintTransform,
        Offset(layout.childSize.width / 2, 0),
      );
      final colors = Theme.of(context).colorScheme;
      final height = widget.locked ? 48.0 : 62.0;
      final lift = MediaQuery.disableAnimationsOf(context)
          ? 0.0
          : widget.lift * 9;
      return Stack(
        children: [
          Positioned(
            left: anchor.dx - 24,
            top: anchor.dy - height - 8 - (widget.locked ? 0 : lift),
            child: Material(
              shape: StadiumBorder(
                side: BorderSide(
                  color: context.shadeColor(ShadeColors.greyBorder),
                ),
              ),
              color: context.shadeColor(ShadeColors.surfaceElevated),
              elevation: 3,
              child: widget.locked
                  ? Semantics(
                      liveRegion: true,
                      label: 'Запись закреплена',
                      child: IconButton(
                        tooltip: 'Остановить и прослушать',
                        onPressed: widget.onStop,
                        icon: const Icon(Icons.stop_rounded),
                      ),
                    )
                  : SizedBox(
                      key: const Key('voice-lock-guide'),
                      height: height,
                      width: 48,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.lock_open_rounded,
                            size: 21,
                            color: Color.lerp(
                              colors.onSurfaceVariant,
                              colors.primary,
                              widget.lift,
                            ),
                          ),
                          Icon(
                            Icons.keyboard_arrow_up_rounded,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      );
    },
    child: widget.child,
  );
}

class VoiceClipPreview extends StatelessWidget {
  const VoiceClipPreview({
    super.key,
    required this.samples,
    required this.position,
    required this.duration,
    required this.playing,
    required this.onListen,
    this.onSeek,
    this.tooltip,
  });

  final List<double> samples;
  final Duration position;
  final Duration duration;
  final bool playing;
  final VoidCallback? onListen;
  final ValueChanged<Duration>? onSeek;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: context.shadeAccent.withValues(alpha: .16),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: tooltip ?? (playing ? 'Пауза' : 'Воспроизвести'),
            onPressed: onListen,
            icon: AnimatedSwitcher(
              duration: ShadeMotion.duration(context, 160),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(playing),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: VoiceWaveform(
              samples: samples,
              position: position.inMilliseconds.toDouble(),
              duration: duration.inMilliseconds.toDouble(),
              color: colors.onSurface,
              onSeek: onSeek == null || duration <= Duration.zero
                  ? null
                  : (ms) => onSeek!(Duration(milliseconds: ms.round())),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            flex: 2,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _clock(
                  playing || position > Duration.zero ? position : duration,
                ),
                style: _digits.copyWith(color: colors.onSurface, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
      ),
    );
  }
}
