import 'package:flutter/widgets.dart';
import 'package:shade/core/widgets/shade_motion.dart';

/// Animates the incoming panel or the live avatar, never an outgoing copy.
/// Keep this widget mounted and give it the selection, not the current draft.
class ShadeStudioMotion extends StatefulWidget {
  const ShadeStudioMotion.section({
    super.key,
    required int index,
    required this.child,
    this.enabled = true,
  })  : _index = index,
        _frame = null;

  const ShadeStudioMotion.frame({
    super.key,
    required Object? selection,
    required this.child,
    this.enabled = true,
  })  : _index = null,
        _frame = selection;

  final int? _index;
  final Object? _frame;
  final Widget child;

  /// Turn off transforms while the user is positioning a crop.
  final bool enabled;

  @override
  State<ShadeStudioMotion> createState() => _ShadeStudioMotionState();
}

class _ShadeStudioMotionState extends State<ShadeStudioMotion>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: 1);
  late final _progress =
      _controller.drive(CurveTween(curve: Curves.easeOutCubic));
  bool _reduced = false;
  bool _backward = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (_reduced && _controller.isAnimating) _controller.value = 1;
  }

  @override
  void didUpdateWidget(ShadeStudioMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    final index = widget._index;
    final previous = oldWidget._index;
    if (!widget.enabled || _reduced || (index == null) != (previous == null)) {
      if (_controller.isAnimating) _controller.value = 1;
      return;
    }
    if (index == previous && widget._frame == oldWidget._frame) return;
    _backward = index != null && previous != null && index < previous;
    _controller
      ..duration = index == null
          ? const Duration(milliseconds: 180)
          : ShadeMotion.screenDuration
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (widget._index == null) {
      return ScaleTransition(
        scale: _progress.drive(Tween(begin: .96, end: 1.0)),
        child: widget.child,
      );
    }
    return SlideTransition(
      textDirection: Directionality.of(context),
      position: _progress.drive(Tween(
        begin: Offset(_backward ? -.025 : .025, 0),
        end: Offset.zero,
      )),
      child: FadeTransition(
        opacity: _progress.drive(Tween(begin: .84, end: 1.0)),
        child: widget.child,
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
