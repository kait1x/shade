import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/chat_connections.dart';
import '../theme/shade_theme.dart';
import 'shade_glass.dart';
import 'shade_motion.dart';

const _stages = ['Зарождение', 'Рост', 'Стабильность', 'Сила'];
const _thresholds = ['1–2', '3–6', '7–29', '30+'];

class ShadeConnectionBadge extends StatelessWidget {
  const ShadeConnectionBadge({
    super.key,
    required this.value,
    this.profile = false,
  });
  final ChatConnection? value;
  final bool profile;

  @override
  Widget build(BuildContext context) {
    final days = value?.days ?? 0;
    final active = days > 0;
    final duration = ShadeMotion.duration(context, 200);
    final badge = Padding(
      key: ValueKey(days),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _ConnectionMark(
            stage: value?.stage ?? 0, size: profile ? 17 : 13, faded: !active),
        if (active) ...[
          const SizedBox(width: 4),
          Text('$days',
              textScaler:
                  MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
              style: TextStyle(
                  fontSize: 10,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  color: context.shadeColor(ShadeColors.textPrimary))),
        ],
      ]),
    );
    final visual = AnimatedOpacity(
      duration: duration,
      opacity: active ? 1 : .66,
      child: ShadeFrosted(
        radius: 10,
        child: duration == Duration.zero
            ? badge
            : AnimatedSwitcher(
                duration: duration,
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: animation.drive(Tween(begin: .86, end: 1.0)),
                    child: child,
                  ),
                ),
                child: badge,
              ),
      ),
    );
    void open() => ShadeGlass.showSheet<void>(
          context,
          builder: (context) => SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.shadeColor(ShadeColors.textMuted),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: const SizedBox(width: 30, height: 3),
                ),
              ),
              ShadeConnectionDetails(value: value),
            ]),
          ),
        );
    return Semantics(
      button: true,
      label: active
          ? 'Связь, дней: $days'
          : value == null
              ? 'Связь, как начать'
              : 'Связь угасла',
      onTap: open,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: open,
            child: profile
                ? ConstrainedBox(
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 44),
                    child:
                        Center(widthFactor: 1, heightFactor: 1, child: visual),
                  )
                : visual,
          ),
        ),
      ),
    );
  }
}

class ShadeConnectionDetails extends StatelessWidget {
  const ShadeConnectionDetails({super.key, required this.value});
  final ChatConnection? value;

  @override
  Widget build(BuildContext context) {
    final data = value;
    final days = data?.days ?? 0;
    final stage = data?.stage ?? 0;
    final subtitle = data == null
        ? 'Связь начинается в день, когда вы оба напишете друг другу.'
        : days == 0
            ? 'Связь притихла. Рекорд сохраняется.'
            : 'День засчитывается, когда вы оба написали друг другу.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 26),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _ConnectionMark(stage: stage, size: 24, faded: days == 0),
          const SizedBox(width: 8),
          Expanded(
              child:
                  Text('Связь', style: Theme.of(context).textTheme.titleLarge)),
          if (stage > 0)
            Flexible(
                child: Text(_stages[stage - 1],
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
        const SizedBox(height: 10),
        Text(subtitle,
            style: TextStyle(
                color: context.shadeColor(ShadeColors.textSecondary))),
        if (data != null) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 16, runSpacing: 4, children: [
            Text('Сейчас: $days дн.'),
            Text('Рекорд: ${data.record} дн.'),
          ]),
        ],
        const SizedBox(height: 18),
        Semantics(
          child: Row(children: [
            for (var index = 1; index <= _stages.length; index++)
              Expanded(
                  child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 4),
                child: Semantics(
                  label: '${_stages[index - 1]}, ${_thresholds[index - 1]} дн.',
                  selected: index == stage,
                  excludeSemantics: true,
                  child: Column(children: [
                    AnimatedContainer(
                      duration: ShadeMotion.duration(context, 180),
                      height: 2,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
                        color: context.shadeColor(index <= stage
                            ? ShadeColors.textPrimary
                            : ShadeColors.greyBorder),
                      ),
                    ),
                    const SizedBox(height: 7),
                    _ConnectionMark(
                        stage: index, size: 19, faded: index > stage),
                    const SizedBox(height: 3),
                    Text(_thresholds[index - 1],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: context.shadeColor(index == stage
                                ? ShadeColors.textPrimary
                                : ShadeColors.textSecondary))),
                  ]),
                ),
              )),
          ]),
        ),
      ]),
    );
  }
}

class _ConnectionMark extends StatelessWidget {
  const _ConnectionMark({
    required this.stage,
    required this.size,
    required this.faded,
  });

  final int stage;
  final double size;
  final bool faded;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _ConnectionMarkPainter(
            stage, faded, context.shadeColor(ShadeColors.textPrimary)),
      );
}

class _ConnectionMarkPainter extends CustomPainter {
  const _ConnectionMarkPainter(this.stage, this.faded, this.color);

  final int stage;
  final bool faded;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * .47;
    final petal = Path()
      ..moveTo(0, -radius * .15)
      ..quadraticBezierTo(-radius * .56, -radius * .58, 0, -radius)
      ..quadraticBezierTo(radius * .56, -radius * .58, 0, -radius * .15)
      ..close();
    final paint = Paint();
    final count = stage < 3 ? math.max(1, stage) : 4;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (count < 4) canvas.rotate(math.pi / 4);
    for (var index = 0; index < count; index++) {
      final alpha = switch (stage) {
        0 => .75,
        1 => .82,
        2 => index == 0 ? .9 : .65,
        3 => index == 0 || index == 3 ? .95 : .60,
        _ => 1.0,
      };
      paint.color = color.withValues(alpha: faded ? alpha * .52 : alpha);
      canvas.drawPath(petal, paint);
      canvas.rotate(count == 2 ? math.pi : math.pi / 2);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ConnectionMarkPainter oldDelegate) =>
      stage != oldDelegate.stage ||
      faded != oldDelegate.faded ||
      color != oldDelegate.color;
}
