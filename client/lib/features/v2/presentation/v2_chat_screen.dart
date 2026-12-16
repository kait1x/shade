/// Диалог native v2: история E2EE, отправка текста с долговечной очередью,
/// reply, статусы queued/blocked/sent/delivered/read по подписанной
/// ack/status-проекции, typing/presence (транспорт поддерживает контракт C2).
///
/// Клавиатура/viewport как в v1 chat_screen: resizeToAvoidBottomInset,
/// reverse ListView с onDrag-dismiss, SafeArea у ввода, масштабирование
/// тулбара под системный шрифт. MessageBubble/MessageInput/AvatarView/тема/
/// empty-states переиспользуются импортом.
library;

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/avatar_view.dart';
import 'package:shade/core/widgets/shade_motion.dart';
import 'package:shade/core/widgets/shade_ui.dart';
import 'package:shade/features/chats/presentation/widgets/message_bubble.dart';
import 'package:shade/features/chats/presentation/widgets/message_input.dart';
import 'package:shade/features/chats/presentation/widgets/shade_chat_search.dart';
import 'package:shade/features/chats/presentation/widgets/typing_message.dart';

import 'package:shade/features/chats/presentation/widgets/chat_message_menu.dart';
import 'package:shade/features/chats/presentation/widgets/chat_location_map.dart';
import 'package:shade/features/chats/presentation/widgets/native_chat_media.dart';
import 'package:shade/features/chats/presentation/widgets/native_voice_composer.dart';
import 'package:shade/features/chats/presentation/widgets/conversation_title.dart';

import 'v2_social.dart';
import 'v2_providers.dart';
import 'package:shade/core/data/shade_drafts.dart';

final _chatDraftsProvider = Provider<ShadeDrafts>((ref) {
  // Changing or ending the active sync session drops the plaintext drafts.
  ref.watch(v2SyncProvider);
  final drafts = ShadeDrafts();
  ref.onDispose(drafts.dispose);
  return drafts;
});

class V2ChatScreen extends ConsumerStatefulWidget {
  final String peer;
  const V2ChatScreen({super.key, required this.peer});

  @override
  ConsumerState<V2ChatScreen> createState() => _V2ChatScreenState();
}

class _V2ChatScreenState extends ConsumerState<V2ChatScreen> {
  final _scroll = ScrollController();
  final _arrivals = <String>{};
  bool _away = false;
  int _unseen = 0;
  bool _searchOpen = false;
  String? _searchRef;

  @override
  void didUpdateWidget(covariant V2ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.peer != oldWidget.peer) {
      _searchOpen = false;
      _searchRef = null;
    }
  }

  void _closeSearch() {
    if (!_searchOpen) return;
    setState(() {
      _searchOpen = false;
      _searchRef = null;
    });
  }

  bool _isSearchable(V2MessageView msg) =>
      msg.peer == widget.peer &&
      msg.status != 'retracted' &&
      !msg.isImage &&
      !msg.mediaPending &&
      msg.mediaId == null &&
      msg.mediaMime == null &&
      msg.imageData == null &&
      msg.text.isNotEmpty &&
      chatCoordinates(msg.text) == null;

  // Keep the draft and the reverse list's ScrollPosition alive while hidden.
  Widget _hideWhile(bool hidden, Widget child) => Offstage(
        offstage: hidden,
        child: ExcludeFocus(
          excluding: hidden,
          child: TickerMode(enabled: !hidden, child: child),
        ),
      );

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (_searchRef != null) return;
    final away = _scroll.offset > 180;
    if (away != _away || (!away && _unseen != 0)) {
      setState(() {
        _away = away;
        if (!away) _unseen = 0;
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toLatest() {
    if (_searchRef != null || !_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic);
    }
  }

  /// Новые сообщения: анимация появления внизу, автоскролл к своим при
  /// чтении истории, счётчик непрочитанных при возврате к последним.
  void _trackArrivals(V2ConversationState? previous, V2ConversationState next) {
    final before = previous?.messages ?? const <V2MessageView>[];
    final after = next.messages;
    if (before.isEmpty || after.isEmpty) return;
    final known = before.map((m) => m.ref).toSet();
    final added = after.where((m) => !known.contains(m.ref)).toList();
    if (added.isEmpty) return;
    if (!_away) {
      _arrivals.addAll(added.map((m) => m.ref));
    } else if (added.any((m) => m.mine)) {
      if (_searchRef != null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toLatest();
      });
    } else {
      _unseen += added.length;
    }
    final active = after.map((m) => m.ref).toSet();
    _arrivals.removeWhere((ref) => !active.contains(ref));
  }

  @override
  Widget build(BuildContext context) {
    final peer = widget.peer;
    final state = ref.watch(v2ConversationProvider(peer));
    final notifier = ref.read(v2ConversationProvider(peer).notifier);
    final sync = ref.watch(v2SyncProvider);
    final account = sync?.account ?? '';
    final isSelf = peer == account;
    final profile = ref.watch(publicProfileProvider(peer)).asData?.value;
    ref.listen(v2ConversationProvider(peer), _trackArrivals);
    ref.listen(v2SyncProvider, (_, __) => _closeSearch());

    final subtitle = isSelf
        ? 'Ваши личные заметки'
        : state.peerOnline == true
            ? 'в сети'
            : null;

    final scaffold = Scaffold(
      backgroundColor: context.shadeColor(ShadeColors.black),
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        toolbarHeight:
            56 + max(0, MediaQuery.textScalerOf(context).scale(16) - 16) * 2,
        shape: Border(
            bottom: BorderSide(
                color: context.shadeColor(ShadeColors.greyBorder), width: .5)),
        leading: BackButton(onPressed: _searchOpen ? _closeSearch : null),
        actions: [
          if (!_searchOpen)
            IconButton(
              tooltip: 'Поиск в переписке',
              icon: const Icon(Icons.search_rounded),
              onPressed: () => setState(() => _searchOpen = true),
            ),
        ],
        leadingWidth: 48,
        titleSpacing: 0,
        title: ConversationTitle(
          avatar: AvatarView(
              image: profile?.image,
              frame: profile?.frame ?? AvatarFrame.none,
              name: peer,
              size: 40,
              saved: isSelf),
          name: isSelf
              ? 'Избранное'
              : profile?.name.isNotEmpty == true
                  ? profile!.name
                  : '@$peer',
          status: subtitle,
          onOpenProfile: !isSelf && ref.watch(v2SocialProvider) != null
              ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => PeerProfile(peer, fromChat: true)))
              : null,
        ),
      ),
      body: Column(children: [
        if (_searchOpen)
          ShadeChatSearchBar(
            revision: state.messages,
            messages: () => state.messages
                .where(_isSearchable)
                .map((m) => ShadeSearchMessage(ref: m.ref, text: m.text)),
            selectedRef: _searchRef,
            onSelect: (ref) {
              if (_searchOpen && _searchRef != ref) {
                setState(() => _searchRef = ref);
              }
            },
            onClose: _closeSearch,
          ),
        Expanded(
            child: ShadeConversationBackground(
                child: _messagesArea(context, state, notifier, account))),
        _hideWhile(
            _searchOpen,
            Column(mainAxisSize: MainAxisSize.min, children: [
              if (state.blocked)
                Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                    child: Text(
                        'Собеседник ещё не перешёл на v2. Сообщения остаются в подписанной очереди и будут доставлены после перехода.',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12))),
              if (state.error != null && state.messages.isNotEmpty)
                Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                    child: Text(
                        'Не удалось выполнить действие. Проверьте подключение и повторите.',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12))),
              if (!isSelf && state.peerTyping) const TypingMessage(),
              if (state.replyTo != null)
                _replyPreview(context, state, notifier, peer, account),
              NativeVoiceComposer(
                key: ValueKey((sync, peer)),
                enabled: !_searchOpen &&
                    (ModalRoute.isCurrentOf(context) ?? true),
                send: notifier.sendVoice,
                builder: (openManual, decorateMic, panel) => MessageInput(
                  draft: account.isEmpty
                      ? null
                      : (store: ref.watch(_chatDraftsProvider), peer: peer),
                  maxLines: MediaQuery.sizeOf(context).height -
                              MediaQuery.viewInsetsOf(context).bottom <
                          600
                      ? 3
                      : 5,
                  onSend: notifier.send,
                  onImageSelected: notifier.sendImage,
                  onVoiceRecord: openManual,
                  voiceButtonBuilder: decorateMic,
                  voiceRecordingPanel: panel,
                  onShareLocation: () =>
                      shareChatLocation(context, notifier.sendLocation),
                  onTyping: notifier.notifyTyping,
                ),
              ),
            ])),
      ]),
    );
    return PopScope(
      canPop: !_searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeSearch();
      },
      child: scaffold,
    );
  }

  Widget _replyPreview(BuildContext context, V2ConversationState state,
      V2ConversationNotifier notifier, String peer, String account) {
    final reply = state.replyTo!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: context.shadeColor(ShadeColors.surfaceElevated),
      child: Row(children: [
        Container(
            width: 3, height: 40, color: context.shadeColor(ShadeColors.cyan)),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(reply.mine ? 'Вы' : '@$peer',
              style: TextStyle(
                  color: context.shadeColor(ShadeColors.cyan),
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
          Text(reply.preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: context.shadeColor(ShadeColors.textSecondary),
                  fontSize: 13)),
        ])),
        IconButton(
            tooltip: 'Отменить ответ',
            icon: Icon(Icons.close_rounded,
                size: 18, color: context.shadeColor(ShadeColors.textMuted)),
            onPressed: notifier.clearReply),
      ]),
    );
  }

  Widget _messagesArea(BuildContext context, V2ConversationState state,
      V2ConversationNotifier notifier, String account) {
    final msgs = state.messages;
    if (state.loading && msgs.isEmpty) {
      return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox.square(
            dimension: 24, child: ShadeLoadingIndicator(strokeWidth: 2)),
        SizedBox(height: 16),
        Text('Открываем переписку',
            style: TextStyle(
                color: context.shadeColor(ShadeColors.textSecondary))),
      ]));
    }
    if (state.error != null && msgs.isEmpty) {
      return SingleChildScrollView(
          child: ShadeEmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Не удалось открыть переписку',
              description:
                  'История остаётся на устройстве. Попробуйте ещё раз.',
              action: OutlinedButton.icon(
                  onPressed: notifier.refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Повторить'))));
    }
    if (msgs.isEmpty) {
      return const Center(
          child: SingleChildScrollView(
              child: ShadeEmptyState(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'Начните разговор',
                  description:
                      'Слова, фотографии, важные моменты.\nВсё начинается с одного сообщения.')));
    }

    bool grouped(V2MessageView a, V2MessageView b) =>
        a.mine == b.mine &&
        groupChatMessages(DateTime.fromMillisecondsSinceEpoch(a.createdAt),
            DateTime.fromMillisecondsSinceEpoch(b.createdAt));

    Widget buildRow(BuildContext context, int index) {
      final reversed = msgs.length - 1 - index;
      if (reversed < 0) {
        return Padding(
            padding: EdgeInsets.symmetric(vertical: 20, horizontal: 32),
            child: Text('Начало переписки',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 11,
                    color: context.shadeColor(ShadeColors.textMuted))));
      }
      final msg = msgs[reversed];
      final previous = reversed > 0 ? msgs[reversed - 1] : null;
      final next = reversed + 1 < msgs.length ? msgs[reversed + 1] : null;
      final time = DateTime.fromMillisecondsSinceEpoch(msg.createdAt);
      final startsDay = previous == null ||
          DateTime.fromMillisecondsSinceEpoch(previous.createdAt).day !=
              time.day ||
          DateTime.fromMillisecondsSinceEpoch(previous.createdAt).month !=
              time.month ||
          DateTime.fromMillisecondsSinceEpoch(previous.createdAt).year !=
              time.year;
      final retracted = msg.status == 'retracted';
      final reply = msg.reply;
      return Column(
          key: ValueKey(msg.ref),
          mainAxisSize: MainAxisSize.min,
          children: [
            if (startsDay) ShadeDateSeparator(date: time),
            ShadeMessageArrival(
                animate: _arrivals.remove(msg.ref),
                child: MessageBubble(
                    text: retracted
                        ? (msg.mine
                            ? 'Сообщение отозвано'
                            : 'Сообщение отозвано отправителем')
                        : msg.mediaPending
                            ? msg.isVoice
                                ? 'Голосовое загружается…'
                                : 'Фото загружается…'
                            : msg.text,
                    timestamp: time,
                    isMine: msg.mine,
                    isEncrypted: true,
                    isImage: !retracted &&
                        (msg.isImage || (msg.mediaPending && !msg.isVoice)),
                    imageData: msg.isImage ? msg.imageData : null,
                    myReaction: retracted ? null : msg.myReaction,
                    peerReaction: retracted ? null : msg.peerReaction,
                    voicePlayer:
                        !retracted && msg.isVoice && msg.imageData != null
                            ? NativeVoicePlayer(
                                key: ValueKey(msg.reactionRef),
                                id: msg.reactionRef,
                                bytes: msg.imageData!,
                                mine: msg.mine)
                            : null,
                    onOpenLocation:
                        !retracted && chatCoordinates(msg.text) != null
                            ? () => openChatLocation(context, msg.text)
                            : null,
                    imageLoading: msg.mediaPending,
                    status: retracted ? 'sent' : msg.status,
                    deliveryLabel: msg.statusLabel,
                    groupedWithPrevious:
                        previous != null && grouped(previous, msg),
                    groupedWithNext: next != null && grouped(msg, next),
                    onContextMenu: (anchor) => _messageMenu(
                        this.context, anchor, msg, notifier, retracted),
                    replyText: reply == null ? null : reply['text'] as String?,
                    replySender: reply == null
                        ? null
                        : reply['from'] == account
                            ? 'Вы'
                            : '@${reply['from']}')),
          ]);
    }

    final selected = _searchRef;
    final target = selected == null
        ? -1
        : msgs.indexWhere((m) => m.ref == selected && _isSearchable(m));
    final anchored = target >= 0;
    const padding = EdgeInsets.only(top: 8, bottom: 12);
    return Stack(children: [
      _hideWhile(
        anchored,
        ListView.builder(
          key: PageStorageKey('v2-messages-${widget.peer}'),
          controller: _scroll,
          reverse: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: padding,
          itemCount: msgs.length + 1,
          itemBuilder: buildRow,
        ),
      ),
      if (anchored)
        ShadeAnchoredChatHistory(
          key: ValueKey(selected),
          reverseCount: msgs.length + 1,
          targetIndex: msgs.length - 1 - target,
          reverseBuilder: buildRow,
          padding: padding,
        ),
      if (!anchored && _away)
        Positioned(
            right: 16,
            bottom: 12,
            child: FloatingActionButton.small(
                key: const Key('jump-to-latest'),
                heroTag: 'v2-latest-${widget.peer}',
                tooltip: _unseen > 0
                    ? 'Новых сообщений: $_unseen. К последним'
                    : 'К последним сообщениям',
                backgroundColor: context.shadeColor(ShadeColors.greyBorder),
                onPressed: _toLatest,
                child: _unseen > 0
                    ? Text('$_unseen',
                        style: const TextStyle(fontWeight: FontWeight.w700))
                    : const Icon(Icons.arrow_downward_rounded, size: 21))),
    ]);
  }

  void _messageMenu(BuildContext context, Rect anchor, V2MessageView msg,
      V2ConversationNotifier notifier, bool retracted) {
    final available =
        !retracted && msg.status != 'queued' && msg.status != 'blocked';

    Future<void> run(Future<void> Function() action, String error) async {
      if (!context.mounted) return;
      try {
        await action();
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error)));
        }
      }
    }

    showChatMessageMenu(
      context,
      anchor: anchor,
      reaction: msg.myReaction,
      onReaction: available && !msg.mediaPending
          ? (emoji) => run(
              () => notifier.react(msg, emoji), 'Не удалось отправить реакцию')
          : null,
      actions: [
        if (!retracted)
          ChatMessageAction(
              label: 'Ответить',
              icon: Icons.reply_rounded,
              onTap: () {
                if (!context.mounted) return;
                _closeSearch();
                notifier.setReply(msg);
              }),
        ChatMessageAction(
            label: 'Удалить у себя',
            icon: Icons.delete_outline_rounded,
            onTap: () => run(() => notifier.deleteLocal(msg.ref),
                'Не удалось удалить сообщение')),
        if (msg.mine && available)
          ChatMessageAction(
              label: 'Отозвать у всех',
              icon: Icons.delete_forever_rounded,
              destructive: true,
              onTap: () => run(() => notifier.retract(msg.ref),
                  'Не удалось отозвать сообщение')),
      ],
    );
  }
}
