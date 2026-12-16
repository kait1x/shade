import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Short, shared transitions. No repeating work when system motion is disabled.
abstract final class ShadeMotion {
  static void selection(BuildContext context) {
    if (!MediaQuery.disableAnimationsOf(context) &&
        MediaQuery.maybeOf(context)?.accessibleNavigation != true) {
      HapticFeedback.selectionClick();
    }
  }

  static AnimationStyle sheet(BuildContext context) => AnimationStyle(
      duration: duration(context, 240),
      reverseDuration: duration(context, 180));

  static Duration duration(BuildContext context, [int milliseconds = 200]) =>
      MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : Duration(milliseconds: milliseconds);

  static const screenDuration = Duration(milliseconds: 220);

  /// Same entrance for native routes and in-page web panels.
  static Widget screen(
    BuildContext context,
    Animation<double> animation,
    Widget child, {
    bool lateral = false,
  }) {
    final progress = MediaQuery.disableAnimationsOf(context)
        ? const AlwaysStoppedAnimation(1.0)
        : animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return SlideTransition(
      position: progress.drive(
        Tween(
          begin: lateral ? const Offset(.035, 0) : const Offset(0, .018),
          end: Offset.zero,
        ),
      ),
      textDirection: Directionality.of(context),
      child: FadeTransition(
        opacity: progress.drive(Tween(begin: .84, end: 1.0)),
        child: child,
      ),
    );
  }
}

/// Animates a destination change without replacing its subtree or scroll state.
class ShadeScreenEntrance extends StatefulWidget {
  const ShadeScreenEntrance({
    super.key,
    required this.activation,
    required this.child,
    this.openOnMount = false,
    this.lateral = false,
  });

  final Object activation;
  final Widget child;
  final bool openOnMount;
  final bool lateral;

  @override
  State<ShadeScreenEntrance> createState() => _ShadeScreenEntranceState();
}

class _ShadeScreenEntranceState extends State<ShadeScreenEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: ShadeMotion.screenDuration,
    value: 1,
  );
  bool _first = true;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      _progress.value = 1;
    } else if (_first && widget.openOnMount) {
      _progress.forward(from: 0);
    }
    _first = false;
  }

  @override
  void didUpdateWidget(covariant ShadeScreenEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activation != oldWidget.activation && !_reduced) {
      _progress.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => ShadeMotion.screen(
        context,
        _progress,
        widget.child,
        lateral: widget.lateral,
      );

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }
}

class ShadeLoadingIndicator extends StatelessWidget {
  final double strokeWidth;
  final Color? color;
  const ShadeLoadingIndicator({super.key, this.strokeWidth = 2, this.color});
  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? Semantics(
          label: 'Загрузка',
          child: Icon(Icons.more_horiz_rounded, color: color, size: 22))
      : CircularProgressIndicator(strokeWidth: strokeWidth, color: color);
}

class ShadeMessageArrival extends StatelessWidget {
  final bool animate;
  final Widget child;
  const ShadeMessageArrival(
      {super.key, required this.animate, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
      tween: Tween(begin: animate ? 0 : 1, end: 1),
      duration: ShadeMotion.duration(context, 220),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, value, child) => Opacity(
          opacity: value,
          child: Transform.translate(
              offset: Offset(0, 10 * (1 - value)), child: child)));
}

/// Keeps the existing button semantics and ink feedback while adding touch weight.
class ShadeTapScale extends StatefulWidget {
  final Widget child;
  const ShadeTapScale({super.key, required this.child});
  @override
  State<ShadeTapScale> createState() => _ShadeTapScaleState();
}

class _ShadeTapScaleState extends State<ShadeTapScale> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) => Listener(
      onPointerDown: (_) => setState(() => _pressed = true),
      onPointerUp: (_) => setState(() => _pressed = false),
      onPointerCancel: (_) => setState(() => _pressed = false),
      child: AnimatedScale(
          scale: _pressed && !MediaQuery.disableAnimationsOf(context) ? .97 : 1,
          duration: ShadeMotion.duration(context, 150),
          curve: Curves.easeOutCubic,
          child: widget.child));
}
