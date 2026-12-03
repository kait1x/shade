import 'dart:math' as math;

import 'package:flutter/material.dart';

class VoiceWaveformData {
  const VoiceWaveformData.empty()
      : samples = const [],
        duration = 0;

  const VoiceWaveformData._(this.samples, this.duration);

  factory VoiceWaveformData.fromMap(Object? value) {
    if (value is! Map) return const VoiceWaveformData.empty();
    final duration = value['duration'];
    final samples = value['samples'];
    if (duration is! num ||
        !duration.isFinite ||
        duration <= 0 ||
        samples is! List ||
        samples.length > 64) {
      return const VoiceWaveformData.empty();
    }
    return VoiceWaveformData._(
      List<double>.unmodifiable(samples.map((sample) =>
          sample is num && sample.isFinite
              ? sample.clamp(0, 1).toDouble()
              : 0.0)),
      duration.toDouble(),
    );
  }

  final List<double> samples;
  final double duration;
}

class VoiceWaveform extends StatefulWidget {
  const VoiceWaveform({
    super.key,
    required this.samples,
    required this.position,
    required this.duration,
    required this.color,
    this.onSeek,
  });

  final List<double> samples;
  final double position;
  final double duration;
  final Color color;
  final ValueChanged<double>? onSeek;

  @override
  State<VoiceWaveform> createState() => _VoiceWaveformState();
}

class _VoiceWaveformState extends State<VoiceWaveform> {
  double? _dragPosition;

  @override
  void didUpdateWidget(VoiceWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onSeek == null) _dragPosition = null;
  }

  @override
  Widget build(BuildContext context) {
    final duration = widget.duration > 0 ? widget.duration : 1.0;
    final position =
        (_dragPosition ?? widget.position).clamp(0, duration).toDouble();
    final seek = widget.onSeek;

    return SizedBox(
      height: 36,
      child: CustomPaint(
        painter: _WaveformPainter(
          widget.samples,
          position / duration,
          widget.color,
          Directionality.of(context),
        ),
        child: seek == null
            ? const SizedBox.expand()
            : Semantics(
                label: 'Перемотка голосового сообщения',
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    padding: EdgeInsets.zero,
                    trackShape: const RoundedRectSliderTrackShape(),
                    thumbShape: SliderComponentShape.noThumb,
                    overlayShape: SliderComponentShape.noOverlay,
                    activeTrackColor: Colors.transparent,
                    inactiveTrackColor: Colors.transparent,
                  ),
                  child: Slider(
                    value: position,
                    max: duration,
                    onChanged: (value) => setState(() => _dragPosition = value),
                    onChangeEnd: (value) {
                      setState(() => _dragPosition = null);
                      seek(value);
                    },
                  ),
                ),
              ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter(
      this.samples, this.progress, this.color, this.direction);

  final List<double> samples;
  final double progress;
  final Color color;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (direction == TextDirection.rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final inactive = Paint()..color = color.withAlpha(90);
    final active = Paint()..color = color;
    if (samples.isEmpty) {
      final track = Rect.fromLTWH(0, (size.height - 2) / 2, size.width, 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(track, const Radius.circular(1)),
        inactive,
      );
      if (progress > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, track.top, size.width * progress, track.height),
            const Radius.circular(1),
          ),
          active,
        );
      }
      return;
    }

    final binWidth = size.width / samples.length;
    final barWidth = math.min(3.0, binWidth * 0.68);
    final radius = Radius.circular(barWidth / 2);
    for (var index = 0; index < samples.length; index++) {
      final center = (index + 0.5) * binWidth;
      final height = 3 + math.sqrt(samples[index]) * (size.height - 11);
      final bar = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(center, size.height / 2),
          width: barWidth,
          height: height,
        ),
        radius,
      );
      canvas.drawRRect(
          bar, center <= size.width * progress ? active : inactive);
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter previous) =>
      previous.samples != samples ||
      previous.progress != progress ||
      previous.color != color ||
      previous.direction != direction;
}
