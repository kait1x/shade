import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_glass.dart';
import 'package:shade/core/widgets/shade_motion.dart';

import 'chat_reactions.dart';

class ChatMessageAction {
  const ChatMessageAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.destructive = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool destructive;
}

/// Shows actions beside the message's [anchor] in global coordinates.
Future<void> showChatMessageMenu(
  BuildContext context, {
  required Rect anchor,
  String? reaction,
  ValueChanged<String?>? onReaction,
  required List<ChatMessageAction> actions,
}) async {
  if (onReaction == null && actions.isEmpty) return;

  ShadeMotion.selection(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final overlayAnchor = Rect.fromPoints(
    overlay.globalToLocal(anchor.topLeft),
    overlay.globalToLocal(anchor.bottomRight),
  );

  final selected = await navigator.push<VoidCallback>(RawDialogRoute(
    // Keeping the composer focused keeps a reversed chat's anchor in place.
    requestFocus: false,
    barrierColor: Colors.transparent,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: ShadeMotion.duration(context, 180),
    pageBuilder: (routeContext, _, __) => themes.wrap(
      _ChatMessageMenu(
        anchor: overlayAnchor,
        reaction: reaction,
        onReaction: onReaction,
        actions: actions,
        onSelect: (callback) {
          if (ModalRoute.of(routeContext)?.isCurrent == true) {
            Navigator.of(routeContext).pop(callback);
          }
        },
      ),
    ),
  ));
  if (context.mounted) selected?.call();
}

class _ChatMessageMenu extends StatelessWidget {
  const _ChatMessageMenu({
    required this.anchor,
    required this.reaction,
    required this.onReaction,
    required this.actions,
    required this.onSelect,
  });

  final Rect anchor;
  final String? reaction;
  final ValueChanged<String?>? onReaction;
  final List<ChatMessageAction> actions;
  final ValueChanged<VoidCallback> onSelect;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final safeInsets = EdgeInsets.fromLTRB(
      math.max(media.viewPadding.left, media.viewInsets.left) + 8,
      math.max(media.viewPadding.top, media.viewInsets.top) + 8,
      math.max(media.viewPadding.right, media.viewInsets.right) + 8,
      math.max(media.viewPadding.bottom, media.viewInsets.bottom) + 8,
    );
    final light = Theme.of(context).brightness == Brightness.light;
    final pick = onReaction;

    return Stack(fit: StackFit.expand, children: [
      IgnorePointer(
        child: ClipPath(
          clipper: _MessageFocus(anchor),
          child: BackdropFilter(
            enabled: !media.disableAnimations,
            filter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
            child: ColoredBox(color: Color(light ? 0x52000000 : 0x88000000)),
          ),
        ),
      ),
      CustomSingleChildLayout(
        delegate: _MenuPosition(anchor, safeInsets),
        child: Semantics(
          namesRoute: true,
          label: 'Действия с сообщением',
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pick != null)
                  _GlassPanel(
                    radius: 26,
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: constraints.maxWidth,
                          ),
                          child: IconButtonTheme(
                            data: IconButtonThemeData(
                              style: IconButton.styleFrom(
                                fixedSize: const Size.square(39),
                                minimumSize: const Size.square(39),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                            child: ChatReactionPicker(
                              selected: reaction,
                              compact: true,
                              onPick: (emoji) {
                                ShadeMotion.selection(context);
                                onSelect(() => pick(emoji));
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (pick != null && actions.isNotEmpty)
                  const SizedBox(height: 8),
                if (actions.isNotEmpty)
                  _GlassPanel(
                    radius: 17,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final action in actions)
                            _actionButton(context, action, light: light),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _actionButton(
    BuildContext context,
    ChatMessageAction action, {
    required bool light,
  }) {
    final destructive =
        light ? const Color(0xFFB91C1C) : const Color(0xFFFF8B87);
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: action.destructive
            ? destructive
            : context.shadeColor(ShadeColors.textPrimary),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        alignment: AlignmentDirectional.centerStart,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: () => onSelect(action.onTap),
      child: Row(children: [
        Icon(action.icon,
            size: 20,
            color: action.destructive
                ? destructive
                : context.shadeColor(ShadeColors.textSecondary)),
        const SizedBox(width: 11),
        Flexible(child: Text(action.label)),
      ]),
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({required this.radius, required this.child});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(radius);
    final light = Theme.of(context).brightness == Brightness.light;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        blendMode: BlendMode.src,
        child: DecoratedBox(
          decoration: ShadeGlass.graphite(borderRadius, light: light),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

class _MenuPosition extends SingleChildLayoutDelegate {
  const _MenuPosition(this.anchor, this.insets);

  static const _gap = 8.0;
  final Rect anchor;
  final EdgeInsets insets;

  Rect _viewport(Size size) => Rect.fromLTRB(
        insets.left,
        insets.top,
        math.max(insets.left, size.width - insets.right),
        math.max(insets.top, size.height - insets.bottom),
      );

  double _above(Rect viewport) =>
      (anchor.top - viewport.top - _gap).clamp(0, viewport.height);

  double _below(Rect viewport) =>
      (viewport.bottom - anchor.bottom - _gap).clamp(0, viewport.height);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final viewport = _viewport(constraints.biggest);
    final largestSide = math.max(_above(viewport), _below(viewport));
    final width = math.min(260.0, viewport.width);
    // Keep room for the reaction row and at least one action on short screens.
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: largestSide >= 112 ? largestSide : viewport.height,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final viewport = _viewport(size);
    final below = _below(viewport);
    final above = _above(viewport);
    final fitsBelow = below >= childSize.height;
    final fitsAbove = above >= childSize.height;
    final placeBelow = fitsBelow || (!fitsAbove && below >= above);
    final left = anchor.center.dx <= viewport.center.dx
        ? anchor.left
        : anchor.right - childSize.width;
    final top = placeBelow
        ? anchor.bottom + _gap
        : anchor.top - _gap - childSize.height;
    return Offset(
      left.clamp(viewport.left, viewport.right - childSize.width),
      top.clamp(viewport.top, viewport.bottom - childSize.height),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.insets != insets;
}

class _MessageFocus extends CustomClipper<Path> {
  const _MessageFocus(this.anchor);

  final Rect anchor;

  @override
  Path getClip(Size size) {
    final bounds = Offset.zero & size;
    final highlighted = anchor.inflate(2).intersect(bounds);
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(bounds)
      ..addRRect(RRect.fromRectAndRadius(
          highlighted.isEmpty ? Rect.zero : highlighted,
          const Radius.circular(17)));
  }

  @override
  bool shouldReclip(_MessageFocus oldClipper) => oldClipper.anchor != anchor;
}
