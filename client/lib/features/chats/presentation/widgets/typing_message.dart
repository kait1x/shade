import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';

class TypingMessage extends StatefulWidget {
  const TypingMessage({super.key, this.expiresAt});

  // The web transport sends a deadline. Android clears its typing flag itself.
  final int? expiresAt;

  @override
  State<TypingMessage> createState() => _TypingMessageState();
}

class _TypingMessageState extends State<TypingMessage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1260),
  );
  Timer? _timer;
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(TypingMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expiresAt != oldWidget.expiresAt) {
      _scheduleExpiry();
      _updateMotion();
    }
  }

  void _scheduleExpiry() {
    _timer?.cancel();
    final expiry = widget.expiresAt;
    if (expiry == null) {
      _visible = true;
      return;
    }
    final remaining = expiry - DateTime.now().millisecondsSinceEpoch;
    _visible = remaining > 0;
    if (_visible) {
      _timer = Timer(Duration(milliseconds: remaining), () {
        setState(() => _visible = false);
        _updateMotion();
      });
    }
  }

  void _updateMotion() {
    if (_visible && !MediaQuery.disableAnimationsOf(context)) {
      if (!_motion.isAnimating) _motion.repeat();
    } else {
      _motion.stop();
      _motion.value = 0;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final dotColor = context.shadeColor(ShadeColors.textSecondary);
    final animate = !MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: 'Собеседник печатает',
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 3, 16, 6),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          decoration: BoxDecoration(
            color: context.shadeColor(const Color(0xFF171719)),
            border:
                Border.all(color: context.shadeColor(ShadeColors.greyBorder)),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(15),
              topRight: Radius.circular(15),
              bottomRight: Radius.circular(15),
              bottomLeft: Radius.circular(5),
            ),
          ),
          child: AnimatedBuilder(
            animation: _motion,
            builder: (context, _) => SizedBox(
              height: 13,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (index) {
                  final phase = (_motion.value - index * .16) % 1;
                  final wave = animate && phase < .62
                      ? math.pow(math.sin(math.pi * phase / .62), 2).toDouble()
                      : 0.0;
                  return Transform.translate(
                    offset: Offset(0, -3.4 * wave),
                    child: Container(
                      width: 5.5,
                      height: 5.5,
                      margin: const EdgeInsets.symmetric(horizontal: 3.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dotColor.withValues(alpha: .64 + .36 * wave),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
