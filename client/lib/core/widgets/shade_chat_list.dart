import 'dart:async';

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
  const ShadeChatsAppBar({super.key});

  @override
  Widget build(BuildContext context) => SliverAppBar(
        pinned: true,
        primary: false,
        backgroundColor: context.shadeColor(ShadeColors.black),
        surfaceTintColor: Colors.transparent,
        toolbarHeight: 44,
        titleSpacing: 18,
        title: const Row(mainAxisSize: MainAxisSize.min, children: [
          ShadeLogo(size: 22),
          SizedBox(width: 9),
          Flexible(
              child: Text(
            'SHADE',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 2.8),
          )),
        ]),
      );
}

class ShadeChatsHeader extends StatelessWidget {
  const ShadeChatsHeader({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onQueryChanged,
    required this.filter,
    required this.onFilterChanged,
  });

  final ShadeChatFilter filter;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<ShadeChatFilter> onFilterChanged;

  @override
  Widget build(BuildContext context) {
    final duration = ShadeMotion.duration(context, 200);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 3, 18, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Сообщения',
            style: TextStyle(
                fontSize: 25,
                height: 1.12,
                fontWeight: FontWeight.w700,
                letterSpacing: -.55)),
        const SizedBox(height: 8),
        _searchField(context, duration),
        const SizedBox(height: 3),
        Wrap(spacing: 6, children: [
          for (final option in ShadeChatFilter.values) _filter(context, option),
        ]),
      ]),
    );
  }

  Widget _searchField(BuildContext context, Duration duration) {
    final radius = BorderRadius.circular(11);
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, child) => AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: context.shadeColor(ShadeColors.surfaceCard),
          borderRadius: radius,
          border: Border.all(
            color: focusNode.hasFocus
                ? context.shadeColor(ShadeColors.textMuted)
                : context.shadeColor(ShadeColors.greyBorder),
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
          hintStyle: const TextStyle(color: Color(0xFF99999F)),
          filled: false,
          isDense: true,
          prefixIcon: const Icon(Icons.search_rounded,
              size: 17, color: Color(0xFF99999F)),
          prefixIconConstraints: const BoxConstraints(minWidth: 36),
          contentPadding:
              const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          suffixIconConstraints: const BoxConstraints(),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: 'Очистить поиск',
                    constraints:
                        const BoxConstraints(minWidth: 40, minHeight: 38),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () {
                      controller.clear();
                      onQueryChanged('');
                    },
                  ),
          ),
        ),
      ),
    );
  }

  Widget _filter(BuildContext context, ShadeChatFilter option) {
    final selected = filter == option;
    return ChoiceChip(
      key: ValueKey('shade-chat-filter-${option.name}'),
      label: Text(option.label),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: context.shadeColor(
            selected ? ShadeColors.black : ShadeColors.textSecondary),
      ),
      selectedColor: context.shadeColor(ShadeColors.textPrimary),
      backgroundColor: context.shadeColor(ShadeColors.black),
      side: BorderSide(
          color: context.shadeColor(
              selected ? ShadeColors.textPrimary : ShadeColors.greyBorder)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onSelected: (active) {
        if (!active) return;
        ShadeMotion.selection(context);
        onFilterChanged(option);
      },
    );
  }
}

class ShadeComposeButton extends StatelessWidget {
  const ShadeComposeButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 48,
        child: ShadeTapScale(
          child: ShadeFrosted(
              blur: true,
              radius: 16,
              child: FloatingActionButton(
                key: const ValueKey('v2-compose'),
                heroTag: null,
                tooltip: 'Новый чат',
                elevation: 0,
                highlightElevation: 0,
                backgroundColor: Colors.transparent,
                foregroundColor: context.shadeColor(ShadeColors.textPrimary),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
                onPressed: onPressed,
                child: const Icon(Icons.edit_outlined, size: 20),
              )),
        ),
      );
}

class ShadeChatRow extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    final unread = unreadCount > 0;
    final statusIcon = _statusIcon(context, status);
    return Material(
      color: selected
          ? context.shadeColor(ShadeColors.surfaceCard)
          : Colors.transparent,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onAction == null ? null : () => _menu(context),
        onSecondaryTapUp: onAction == null
            ? null
            : (event) => _menu(context, event.globalPosition),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            child: Row(children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: Row(children: [
                      Flexible(child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 15,
                                color:
                                    context.shadeColor(ShadeColors.textPrimary),
                                fontWeight: unread
                                    ? FontWeight.w700
                                    : FontWeight.w600))),
                    if (connection case final value?)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6, end: 5),
                        child: ShadeConnectionBadge(value: value),
                      ),
                    ])),
                    if (pinned || favorite)
                      Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: Icon(
                            pinned
                                ? Icons.push_pin_outlined
                                : Icons.star_border_rounded,
                            semanticLabel:
                                pinned ? 'Закреплён' : 'Избранный чат',
                            size: 13,
                            color: context.shadeColor(ShadeColors.textMuted)),
                      ),
                    if (time != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        _formatTime(context, time!),
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 11,
                          color: unread
                              ? context.shadeColor(ShadeColors.textPrimary)
                              : context.shadeColor(ShadeColors.textMuted),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 2),
                  Row(children: [
                    if (statusIcon != null) ...[
                      statusIcon,
                      const SizedBox(width: 5)
                    ],
                    if (!confirmed) ...[
                      Tooltip(
                        message: 'Код безопасности пока не сверен',
                        child: Icon(Icons.gpp_maybe_outlined,
                            size: 14,
                            color: context.shadeColor(ShadeColors.textMuted)),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Expanded(
                        child: ShadeChatPreview(
                            expiresAt: typingUntil,
                            child: Text(preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 13,
                                    color: unread
                                        ? context
                                            .shadeColor(ShadeColors.textPrimary)
                                        : context.shadeColor(
                                            ShadeColors.textSecondary))))),
                    if (unread)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Badge(
                          backgroundColor:
                              context.shadeColor(ShadeColors.textPrimary),
                          textColor: context.shadeColor(ShadeColors.black),
                          textStyle: const TextStyle(
                              fontSize: 10, fontWeight: FontWeight.w700),
                          label: Text(unreadCount > 99 ? '99+' : '$unreadCount',
                              semanticsLabel: '$unreadCount непрочитанных'),
                        ),
                      ),
                  ]),
                ],
              )),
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
        message: label,
        child: Icon(icon,
            size: 14,
            color: status == 'read'
                ? context.shadeColor(ShadeColors.textPrimary)
                : context.shadeColor(ShadeColors.textMuted)));
  }

  static String _formatTime(BuildContext context, int ms) {
    final time = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    if (DateUtils.isSameDay(time, now)) {
      return MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(time),
        alwaysUse24HourFormat: true,
      );
    }
    final day = time.day.toString().padLeft(2, '0');
    final month = time.month.toString().padLeft(2, '0');
    if (time.year == now.year) return '$day.$month';
    return '$day.$month.${(time.year % 100).toString().padLeft(2, '0')}';
  }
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
