import 'dart:async';
import 'dart:typed_data';

import '../data/chat_connections.dart';
import 'shade_connection.dart';
import 'shade_glass.dart';
import 'package:flutter/material.dart';

import 'package:shade/core/theme/shade_theme.dart';
import 'shade_logo.dart';
import '../data/shade_chat_preferences.dart';
import 'shade_motion.dart';

/// The native and web chat lists use the same visual components.
class ShadeChatsAppBar extends StatelessWidget {
  const ShadeChatsAppBar({super.key, this.onCompose});

  final VoidCallback? onCompose;

  @override
  Widget build(BuildContext context) => SliverAppBar(
        pinned: true,
        primary: false,
        backgroundColor: context.shadeColor(ShadeColors.chatListCanvas),
        surfaceTintColor: Colors.transparent,
        toolbarHeight: 60,
        titleSpacing: 18,
        automaticallyImplyLeading: false,
        centerTitle: false,
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('Сообщения',
              maxLines: 1,
              style: TextStyle(
                  fontSize: 25,
                  height: 1.12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.55)),
        ),
        actionsPadding: const EdgeInsetsDirectional.only(end: 16),
        actions: [
          ExcludeSemantics(
            child: Padding(
              padding: EdgeInsetsDirectional.only(end: onCompose == null ? 2 : 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const ShadeLogo(size: 26),
                const SizedBox(width: 4),
                Text('SHADE',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                        color: context.shadeColor(ShadeColors.textSecondary),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.8)),
              ]),
            ),
          ),
          if (onCompose case final compose?)
            Center(child: ShadeComposeButton(onPressed: compose)),
        ],
      );
}

class ShadeChatsHeader extends StatelessWidget {
  const ShadeChatsHeader({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onQueryChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onQueryChanged;

  @override
  Widget build(BuildContext context) {
    final duration = ShadeMotion.duration(context, 200);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: _searchField(context, duration),
    );
  }

  Widget _searchField(BuildContext context, Duration duration) {
    final radius = BorderRadius.circular(12);
    return ShadeFrosted(
      radius: 13,
      blur: true,
      filterBackdrop: false,
      child: ListenableBuilder(
      listenable: focusNode,
      builder: (context, child) => AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: focusNode.hasFocus
                ? context.shadeAccent.withValues(alpha: .64)
                : Colors.transparent,
          ),
        ),
        child: child,
      ),
      child: TextField(
        key: const Key('v2-chat-search'),
        controller: controller,
        focusNode: focusNode,
        onChanged: onQueryChanged,
        textInputAction: TextInputAction.search,
        style: TextStyle(
            fontSize: 14, color: context.shadeColor(ShadeColors.textPrimary)),
        decoration: InputDecoration(
          hintText: 'Поиск в переписках',
          hintStyle:
              TextStyle(color: context.shadeColor(ShadeColors.textSecondary)),
          filled: false,
          isDense: true,
          prefixIcon: ListenableBuilder(
            listenable: Listenable.merge([focusNode, controller]),
            builder: (context, _) {
              final filtering =
                  focusNode.hasFocus || controller.text.isNotEmpty;
              return _ChatSignal(
                child: filtering
                    ? IconButton(
                        tooltip: 'Выйти из поиска',
                        icon: Icon(Icons.arrow_back_rounded,
                            size: 20,
                            color: context.shadeColor(ShadeColors.textPrimary)),
                        onPressed: () {
                          focusNode.unfocus();
                          if (controller.text.isNotEmpty) _clear();
                        },
                      )
                    : Icon(Icons.search_rounded,
                        size: 20,
                        color: context.shadeColor(ShadeColors.textSecondary)),
              );
            },
          ),
          prefixIconConstraints:
              const BoxConstraints.tightFor(width: 48, height: 48),
          contentPadding:
              const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          suffixIconConstraints: const BoxConstraints(),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => _ChatSignal(
                child: value.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Очистить поиск',
                        constraints: const BoxConstraints.tightFor(
                            width: 48, height: 48),
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: _clear,
                      )),
          ),
        ),
      ),
      ),
    );
  }

  void _clear() {
    controller.clear();
    onQueryChanged('');
  }
}

/// Keep the glass dock above the content, reserving room at the list end.
class ShadeChatListLayout extends StatefulWidget {
  const ShadeChatListLayout({
    super.key,
    required this.scrollKey,
    required this.keyboardOpen,
    required this.slivers,
    required this.onCompose,
  });

  final Key scrollKey;
  final bool keyboardOpen;
  final List<Widget> slivers;
  final VoidCallback onCompose;

  @override
  State<ShadeChatListLayout> createState() => _ShadeChatListLayoutState();
}

class _ShadeChatListLayoutState extends State<ShadeChatListLayout> {
  double? _previousBottom;
  bool _reserveGrew = false;

  bool _hasIncreasedReserve() => _reserveGrew;

  @override
  Widget build(BuildContext context) {
    // extendBody injects the dock height and bottom safe area in this padding.
    // Put the inset in the slivers rather than shrinking the scroll viewport.
    final bottom = widget.keyboardOpen ? 0.0 : MediaQuery.paddingOf(context).bottom;
    _reserveGrew = bottom > (_previousBottom ?? bottom);
    _previousBottom = bottom;
    return ColoredBox(
      color: context.shadeColor(ShadeColors.chatListCanvas),
      child: CustomScrollView(
        key: widget.scrollKey,
        physics: _ChatListScrollPhysics(reserveGrew: _hasIncreasedReserve),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          ShadeChatsAppBar(
            onCompose: widget.keyboardOpen ? null : widget.onCompose,
          ),
          ...widget.slivers,
          SliverToBoxAdapter(child: SizedBox(height: bottom + 16)),
        ],
      ),
    );
  }
}

class _ChatListScrollPhysics extends ScrollPhysics {
  const _ChatListScrollPhysics({required this.reserveGrew, super.parent});

  final bool Function() reserveGrew;

  @override
  _ChatListScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _ChatListScrollPhysics(reserveGrew: reserveGrew, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    // The dock or browser toolbar can reduce the viewport at rest. Keep the
    // last row visible when the reader had already reached the end.
    if (!isScrolling &&
        oldPosition.extentBefore > 0 &&
        oldPosition.pixels == oldPosition.maxScrollExtent &&
        (reserveGrew() ||
            newPosition.viewportDimension < oldPosition.viewportDimension)) {
      return newPosition.maxScrollExtent;
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

class ShadeComposeButton extends StatelessWidget {
  const ShadeComposeButton({super.key, required this.onPressed});

  final VoidCallback onPressed;
  static const size = 48.0;

  @override
  Widget build(BuildContext context) {
    final canvas = context.shadeColor(ShadeColors.chatListCanvas);
    final foreground = context.shadeColor(ShadeColors.textPrimary);
    return SizedBox.square(
      dimension: size,
      child: ShadeTapScale(
        child: IconButton.filled(
          key: const ValueKey('v2-compose'),
          tooltip: 'Новый чат',
          style: IconButton.styleFrom(
            shape: const CircleBorder(),
            backgroundColor: Color.alphaBlend(
                foreground.withValues(alpha: .10), canvas),
            foregroundColor: foreground,
            iconSize: 20,
          ),
          onPressed: onPressed,
          icon: const Icon(Icons.edit_square),
        ),
      ),
    );
  }
}

/// Animate only a changed glyph or counter, never the first frame of a
/// recycled row. Remove old labels immediately from paint and semantics.
class _ChatSignal extends StatelessWidget {
  const _ChatSignal({required this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final duration = ShadeMotion.duration(context, 180);
    if (duration == Duration.zero) return child ?? const SizedBox.shrink();
    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: Duration.zero,
      switchInCurve: Curves.easeOutCubic,
      layoutBuilder: (current, _) => current ?? const SizedBox.shrink(),
      transitionBuilder: _reveal,
      child: child,
    );
  }

  static Widget _reveal(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation.drive(Tween(begin: .5, end: 1.0)),
        child: ScaleTransition(
          scale: animation.drive(Tween(begin: .78, end: 1.0)),
          child: child,
        ),
      );
}

class ShadeChatRow extends StatelessWidget {
  static const avatarSize = 46.0;

  const ShadeChatRow({
    super.key,
    required this.title,
    required this.preview,
    required this.avatar,
    required this.onOpen,
    required this.unreadCount,
    required this.confirmed,
    this.selected = false,
    this.time,
    this.status,
    this.typingUntil,
    this.connection,
    this.pinned = false,
    this.favorite = false,
    this.onAction,
    this.mediaMime,
    this.thumbnailKey,
    this.loadThumbnail,
  });

  final String title, preview;
  final Widget avatar;
  final VoidCallback onOpen;
  final int unreadCount;
  final bool confirmed, selected;
  final int? time;
  final String? status;
  final int? typingUntil;
  final ChatConnection? connection;
  final bool pinned, favorite;
  final ValueChanged<ShadeChatAction>? onAction;
  final String? mediaMime;
  final Object? thumbnailKey;
  final Future<Uint8List?> Function()? loadThumbnail;

  @override
  Widget build(BuildContext context) {
    final unread = unreadCount > 0;
    final accent = context.shadeAccent;
    final statusIcon = _statusIcon(context, status);
    final sentAt = time != null && time! > 0 && time! <= 8640000000000000
        ? DateTime.fromMillisecondsSinceEpoch(time!)
        : null;
    final mediaIcon = switch (mediaMime?.split('/').first) {
      'audio' => Icons.mic_none_rounded,
      'video' => Icons.play_arrow_rounded,
      'image' => Icons.photo_outlined,
      _ => null,
    };
    final count = unreadCount > 99 ? '99+' : '$unreadCount';
    return Material(
      animationDuration: ShadeMotion.duration(context, 180),
      color: selected
          ? context.shadeColor(ShadeColors.surfaceElevated)
          : Colors.transparent,
      child: InkWell(
        overlayColor: WidgetStateProperty.resolveWith((states) =>
            accent.withValues(
                alpha: states.contains(WidgetState.pressed) ? .13 : .07)),
        onTap: onOpen,
        onLongPress: onAction == null ? null : () => _menu(context),
        onSecondaryTapUp: onAction == null
            ? null
            : (event) => _menu(context, event.globalPosition),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 66),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(
                  child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                            bottom: BorderSide(
                          color: context
                              .shadeColor(ShadeColors.greyBorder)
                              .withValues(alpha: .10),
                          width: .5,
                        )),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Row(children: [
                              Flexible(
                                  child: Text(title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 16,
                                          color: context.shadeColor(
                                              ShadeColors.textPrimary),
                                          fontWeight: unread
                                              ? FontWeight.w700
                                              : FontWeight.w600))),
                              if (connection case final value?)
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                      start: 6, end: 5),
                                  child: ShadeConnectionBadge(value: value),
                                ),
                            ])),
                            _ChatSignal(
                                child: pinned || favorite
                                    ? Padding(
                                        key: ValueKey(pinned),
                                        padding:
                                            const EdgeInsets.only(right: 5),
                                        child: Icon(
                                            pinned
                                                ? Icons.push_pin_outlined
                                                : Icons.star_border_rounded,
                                            semanticLabel: pinned
                                                ? 'Закреплён'
                                                : 'Избранный чат',
                                            size: 15,
                                            color: context.shadeColor(
                                                ShadeColors.textMuted)),
                                      )
                                    : null),
                            if (sentAt != null) ...[
                              const SizedBox(width: 6),
                              if (statusIcon != null) ...[
                                _ChatSignal(child: statusIcon),
                                const SizedBox(width: 4)
                              ],
                              Tooltip(
                                message:
                                    '${MaterialLocalizations.of(context).formatFullDate(sentAt)}, ${_clock(context, sentAt)}',
                                child: Text(
                                  _formatTime(context, sentAt),
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context
                                        .shadeColor(ShadeColors.textMuted),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ]),
                          const SizedBox(height: 5),
                          Row(children: [
                            if (!confirmed) ...[
                              Tooltip(
                                message: 'Код безопасности пока не сверен',
                                child: Icon(Icons.gpp_maybe_outlined,
                                    size: 14,
                                    color: context
                                        .shadeColor(ShadeColors.textMuted)),
                              ),
                              const SizedBox(width: 5),
                            ],
                            Expanded(
                                child: ShadeChatPreview(
                                    expiresAt: typingUntil,
                                    child: Row(children: [
                                      if (mediaIcon != null) ...[
                                        _ChatMediaPreview(
                                          key: ValueKey(thumbnailKey),
                                          icon: mediaIcon,
                                          load: loadThumbnail,
                                        ),
                                        const SizedBox(width: 5),
                                      ],
                                      Expanded(
                                          child: Text(preview,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                  fontSize: 14,
                                                  color: mediaIcon != null
                                                      ? accent
                                                      : context.shadeColor(unread
                                                          ? ShadeColors
                                                              .textPrimary
                                                          : ShadeColors
                                                              .textSecondary)))),
                                    ]))),
                            _ChatSignal(
                                child: unread
                                    ? Padding(
                                        key: ValueKey(count),
                                        padding: const EdgeInsets.only(left: 8),
                                        child: Badge(
                                          largeSize: 19,
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6),
                                          backgroundColor: context.shadeColor(
                                              ShadeColors.textPrimary),
                                          textColor: context.shadeColor(
                                              ShadeColors.chatListCanvas),
                                          textStyle: const TextStyle(
                                              fontFamily: 'Roboto',
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              fontFeatures: [
                                                FontFeature.tabularFigures()
                                              ]),
                                          label: Text(count,
                                              semanticsLabel:
                                                  '$unreadCount непрочитанных'),
                                        ),
                                      )
                                    : null),
                          ]),
                        ],
                      ))),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, [Offset? point]) async {
    ShadeMotion.selection(context);
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final row = context.findRenderObject() as RenderBox;
    final origin = overlay.globalToLocal(point ??
        row.localToGlobal(Offset(row.size.width - 18, row.size.height)));
    final action = await showMenu<ShadeChatAction>(
      context: context,
      popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : ShadeMotion.sheet(context),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: context.shadeColor(ShadeColors.greyBorder))),
      color: context.shadeColor(ShadeColors.surfaceElevated),
      position: RelativeRect.fromSize(origin & Size.zero, overlay.size),
      items: [
        PopupMenuItem(
          value: ShadeChatAction.pin,
          child: Text(pinned ? 'Открепить чат' : 'Закрепить чат'),
        ),
        PopupMenuItem(
          value: ShadeChatAction.favorite,
          child:
              Text(favorite ? 'Убрать из избранных' : 'Добавить в избранные'),
        ),
      ],
    );
    if (context.mounted && action != null) onAction?.call(action);
  }

  static Widget? _statusIcon(BuildContext context, String? status) {
    final (icon, label) = switch (status) {
      'queued' => (Icons.schedule_rounded, 'В очереди'),
      'blocked' => (Icons.error_outline_rounded, 'Отправка заблокирована'),
      'sent' => (Icons.done_rounded, 'Отправлено'),
      'delivered' => (Icons.done_all_rounded, 'Доставлено'),
      'read' => (Icons.done_all_rounded, 'Прочитано'),
      'retracted' => (Icons.block_rounded, 'Сообщение отозвано'),
      _ => (null, ''),
    };
    if (icon == null) return null;
    return Tooltip(
        key: ValueKey(status),
        message: label,
        child: Icon(icon,
            size: 14,
            color: status == 'read'
                ? context.shadeAccent
                : context.shadeColor(ShadeColors.textMuted)));
  }

  static String _clock(BuildContext context, DateTime time) =>
      MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(time),
        alwaysUse24HourFormat: true,
      );

  static String _formatTime(BuildContext context, DateTime time) {
    final now = DateTime.now();
    if (DateUtils.isSameDay(time, now)) {
      return _clock(context, time);
    }
    final day = time.day.toString().padLeft(2, '0');
    final month = time.month.toString().padLeft(2, '0');
    if (time.year == now.year) return '$day.$month';
    return '$day.$month.${(time.year % 100).toString().padLeft(2, '0')}';
  }
}

class _ChatMediaPreview extends StatefulWidget {
  const _ChatMediaPreview({super.key, required this.icon, this.load});

  final IconData icon;
  final Future<Uint8List?> Function()? load;

  @override
  State<_ChatMediaPreview> createState() => _ChatMediaPreviewState();
}

class _ChatMediaPreviewState extends State<_ChatMediaPreview> {
  Future<Uint8List?>? thumbnail;

  @override
  void initState() {
    super.initState();
    _ensureThumbnail();
  }

  @override
  void didUpdateWidget(_ChatMediaPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureThumbnail();
  }

  void _ensureThumbnail() {
    // The row may first be laid out offstage, without a loader. Retain the
    // same request on return; a changed thumbnailKey creates a new state.
    final load = widget.load;
    if (load == null) return;
    thumbnail ??= Future.microtask(() async {
      if (!mounted) return null;
      try {
        final bytes = await load();
        return mounted && bytes != null && bytes.isNotEmpty ? bytes : null;
      } catch (_) {
        return null;
      }
    });
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: FutureBuilder<Uint8List?>(
          future: thumbnail,
          builder: (_, snapshot) {
            final fallback =
                Icon(widget.icon, size: 16, color: context.shadeAccent);
            final bytes = snapshot.data;
            if (thumbnail == null) return fallback;
            return SizedBox.square(
              dimension: 20,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: bytes == null
                    ? fallback
                    : Image.memory(bytes,
                        fit: BoxFit.cover,
                        cacheWidth: 64,
                        errorBuilder: (_, __, ___) => fallback),
              ),
            );
          },
        ),
      );
}

class ShadeChatPreview extends StatefulWidget {
  const ShadeChatPreview(
      {super.key, required this.expiresAt, required this.child});

  final int? expiresAt;
  final Widget child;

  @override
  State<ShadeChatPreview> createState() => _ShadeChatPreviewState();
}

class _ShadeChatPreviewState extends State<ShadeChatPreview> {
  Timer? _timer;
  bool _typing = false;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(ShadeChatPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expiresAt != widget.expiresAt) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final remaining =
        (widget.expiresAt ?? 0) - DateTime.now().millisecondsSinceEpoch;
    _typing = remaining > 0;
    if (_typing) {
      _timer = Timer(Duration(milliseconds: remaining.clamp(0, 10000)),
          () => setState(() => _typing = false));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _typing
      ? Text('Печатает…',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.shadeColor(ShadeColors.textPrimary)))
      : widget.child;
}

Future<void> changeShadeChatPreference(
    BuildContext context,
    ShadeChatPreferences preferences,
    String peer,
    ShadeChatAction action) async {
  final saved = await preferences.toggle(peer, action);
  if (!saved && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить настройку чата.')));
  }
}
