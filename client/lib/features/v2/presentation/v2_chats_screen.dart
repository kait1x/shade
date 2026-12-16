/// Список чатов native v2: локальный поиск, «Избранное» (self-chat),
/// последние сообщения со статусами веб-контракта. AMOLED-токены темы,
/// loading/error/empty-состояния, semantics. Переиспользует AvatarView,
/// ShadeEmptyState и ShadeLoadingIndicator импортом.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:shade/core/data/shade_chat_preferences.dart';
import 'package:shade/core/services/device_v2/protocol.dart';
import 'package:shade/core/services/device_v2/transport.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_chat_list.dart';
import 'package:shade/core/widgets/avatar_view.dart';
import 'package:shade/core/widgets/shade_motion.dart';
import 'package:shade/core/widgets/shade_new_chat.dart';
import 'package:shade/core/widgets/shade_ui.dart';

import 'v2_social.dart';
import 'v2_providers.dart';

String _contactError(Object error) {
  if (error is ProtocolException) {
    return switch (error.reason) {
      'Genesis digest mismatch' =>
        'Код не совпал. Попросите друга скопировать его ещё раз.',
      'Pinned contact changed' ||
      'Directory rollback or fork' =>
        'Ключи контакта изменились. Сверьте код безопасности с другом.',
      _ => 'Не удалось проверить каталог устройств контакта.',
    };
  }
  if (error is AlphaTransportException) {
    if (error.status == 401) return 'Сессия истекла. Войдите в Shade ещё раз.';
    if (error.status == 429 || error.code == 'rate_limited') {
      return 'Слишком много запросов. Попробуйте через минуту.';
    }
    return 'Сервер отклонил запрос контакта (${error.code}). Проверьте никнейм.';
  }
  return 'Не удалось загрузить контакт. Проверьте подключение и повторите попытку.';
}

class V2ChatsScreen extends ConsumerStatefulWidget {
  const V2ChatsScreen({super.key});

  @override
  ConsumerState<V2ChatsScreen> createState() => _V2ChatsScreenState();
}

class _V2ChatsScreenState extends ConsumerState<V2ChatsScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final _preferences =
      ShadeChatPreferences(ref.read(v2SyncProvider)!.account);
  bool _navigating = false;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _preferences.dispose();
    super.dispose();
  }

  Future<void> _openChat(String peer) async {
    if (_navigating) return;
    _navigating = true;
    _searchFocus.unfocus();
    ShadeMotion.selection(context);
    try {
      await context.push('/chat/$peer');
    } finally {
      _navigating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      backgroundColor: context.shadeColor(ShadeColors.chatListCanvas),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ShadeChatListLayout(
              scrollKey: const PageStorageKey('v2-chats-scroll'),
              keyboardOpen: keyboardOpen,
              onCompose: () => _startNewChat(context),
              slivers: [
                SliverToBoxAdapter(
                  child: ShadeChatsHeader(
                    controller: _search,
                    focusNode: _searchFocus,
                    onQueryChanged:
                        ref.read(v2ChatListProvider.notifier).setQuery,
                  ),
                ),
                ListenableBuilder(
                  listenable: _preferences,
                  builder: (context, _) => Consumer(builder: (context, ref, _) {
                    final state = ref.watch(v2ChatListProvider);
                    final sync = ref.watch(v2SyncProvider);
                    return _content(
                        state,
                        ref.read(v2ChatListProvider.notifier),
                        sync?.account ?? '',
                        sync?.lastError);
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(V2ChatListState state, V2ChatListNotifier notifier,
      String account, String? syncError) {
    if (state.loading && state.chats.isEmpty) {
      return SliverToBoxAdapter(
          child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(children: [
          SizedBox.square(dimension: 22, child: ShadeLoadingIndicator()),
          SizedBox(height: 12),
          Text('Открываем чаты',
              style: TextStyle(
                  color: context.shadeColor(ShadeColors.textSecondary))),
        ]),
      ));
    }
    if (state.error != null && state.chats.isEmpty) {
      return SliverToBoxAdapter(
          child: ShadeEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Не удалось открыть чаты',
        description: 'Переписки сохранены на устройстве.',
        action: OutlinedButton(
            onPressed: notifier.refresh, child: const Text('Повторить')),
      ));
    }
    final groups = List.generate(3, (_) => <V2ChatSummary>[]);
    for (final chat in state.filtered) {
      groups[_preferences.order(chat.peer)].add(chat);
    }
    final chats = [for (final group in groups) ...group];
    final indices = <String, int>{
      for (var i = 0; i < chats.length; i++) chats[i].peer: i
    };

    return SliverMainAxisGroup(slivers: [
      if (syncError != null)
        SliverToBoxAdapter(
            child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: notifier.refresh,
              icon: const Icon(Icons.cloud_off_outlined, size: 18),
              label: Text(syncError),
            ),
          ),
        )),
      if (chats.isEmpty)
        SliverToBoxAdapter(
            child: ShadeEmptyState(
          icon: state.query.trim().isEmpty
              ? Icons.chat_bubble_outline_rounded
              : Icons.search_off_rounded,
          title: state.query.trim().isNotEmpty
              ? 'Ничего не найдено'
              : 'Начните разговор',
          description: state.query.trim().isNotEmpty
              ? 'Попробуйте другой никнейм или фрагмент сообщения.'
              : 'Найдите собеседника по никнейму.',
        ))
      else
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final chat = chats[index];
              return _ChatTile(
                key: ValueKey(chat.peer),
                chat: chat,
                isSelf: chat.peer == account,
                onOpen: _openChat,
                pinned: _preferences.pinned(chat.peer),
                favorite: _preferences.favorite(chat.peer),
                onAction: chat.peer == account
                    ? null
                    : (action) => changeShadeChatPreference(
                        context, _preferences, chat.peer, action),
              );
            },
            childCount: chats.length,
            findChildIndexCallback: (key) =>
                indices[(key as ValueKey<String>).value],
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 8)),
    ]);
  }

  Future<void> _startNewChat(BuildContext context) async {
    if (_navigating) return;
    _navigating = true;
    _searchFocus.unfocus();
    ShadeMotion.selection(context);
    String? peer;
    try {
      peer = await _showNewChatPage(context);
    } finally {
      _navigating = false;
    }
    if (mounted && peer != null) await _openChat(peer);
  }

  /// Open above the tab shell, as on mobile web. The result is only delivered
  /// to _startNewChat after the native contact flow completes successfully.
  Future<String?> _showNewChatPage(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push<String>(
        PageRouteBuilder<String>(
          transitionDuration: ShadeMotion.duration(
              context, ShadeMotion.screenDuration.inMilliseconds),
          reverseTransitionDuration: ShadeMotion.duration(context, 180),
          transitionsBuilder: (context, animation, _, child) =>
              ShadeMotion.screen(context, animation, child, lateral: true),
          pageBuilder: (context, _, __) => const _NativeNewChat(),
        ),
      );
}

class _NativeNewChat extends ConsumerStatefulWidget {
  const _NativeNewChat();

  @override
  ConsumerState<_NativeNewChat> createState() => _NativeNewChatState();
}

class _NativeNewChatState extends ConsumerState<_NativeNewChat> {
  final _field = TextEditingController();
  String _enteredDigest = '';
  String _error = '';
  bool _busy = false;
  bool _verify = false;

  String get _peer =>
      _field.text.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '');

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    if (_busy || !mounted) return;
    // A popped route can still be mounted during its reverse transition.
    // A late lookup must not add a contact or pop the previous screen.
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    final peer = _peer;
    if (!accountPattern.hasMatch(peer)) return;
    final digest = _verify
        ? _enteredDigest.toLowerCase().replaceAll(RegExp(r'\s+'), '')
        : '';
    if (digest.isNotEmpty && !hex64Pattern.hasMatch(digest)) {
      setState(
          () => _error = 'Вставьте код целиком. Он состоит из 64 символов.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final social = ref.read(v2SocialProvider);
      final account = social == null ? peer : await social.resolveHandle(peer);
      if (!mounted || !route.isCurrent) return;
      if (account == null) {
        setState(() {
          _busy = false;
          _error = 'Аккаунт с таким никнеймом не найден.';
        });
        return;
      }
      if (account != ref.read(v2SyncProvider)?.account) {
        await ref
            .read(v2ChatListProvider.notifier)
            .addContact(account, digest.isEmpty ? null : digest);
      }
      if (mounted && route.isCurrent) Navigator.pop(context, account);
    } catch (e) {
      if (!mounted || !route.isCurrent) return;
      setState(() {
        _busy = false;
        _error = _contactError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ShadeNewChatForm(
            field: _field,
            fieldKey: const Key('new-chat-account'),
            submitKey: const Key('new-chat-submit'),
            busy: _busy,
            valid: accountPattern.hasMatch(_peer),
            error: _error,
            close: () {
              if (ModalRoute.isCurrentOf(context) == true) {
                Navigator.pop(context);
              }
            },
            onInput: () => setState(() => _error = ''),
            onSubmit: _find,
            verificationField: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const Key('new-chat-verify'),
                    icon: const Icon(Icons.shield_outlined, size: 17),
                    label: Text(_verify ? 'Скрыть сверку' : 'Сверить ключ'),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _verify = !_verify;
                              if (!_verify) {
                                _enteredDigest = '';
                                _error = '';
                              }
                            }),
                  ),
                ),
                if (_verify)
                  TextField(
                    key: const Key('new-chat-digest'),
                    enabled: !_busy,
                    onChanged: (text) => setState(() {
                      _enteredDigest = text;
                      _error = '';
                    }),
                    autocorrect: false,
                    enableSuggestions: false,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Код безопасности',
                      hintText: 'Вставьте скопированный код',
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

class _ChatTile extends StatefulWidget {
  const _ChatTile(
      {super.key,
      required this.chat,
      required this.isSelf,
      required this.onOpen,
      required this.pinned,
      required this.favorite,
      required this.onAction});

  final V2ChatSummary chat;
  final bool isSelf;
  final ValueChanged<String> onOpen;
  final bool pinned, favorite;
  final ValueChanged<ShadeChatAction>? onAction;

  @override
  State<_ChatTile> createState() => _ChatTileState();
}

class _ChatTileState extends State<_ChatTile> {
  late Widget _row = _buildRow(widget.chat, widget.isSelf);

  // Sync produces a fresh summary for every peer. Keep the existing widget for
  // rows whose rendered values did not change; avatar updates listen separately.
  static Object _displayedValues(V2ChatSummary chat, bool isSelf) => (
        chat.peer,
        isSelf,
        chat.confirmed,
        chat.lastAt,
        chat.lastText,
        chat.lastMediaMime,
        chat.thumbnailRef,
        chat.lastMine,
        chat.lastStatus,
        chat.unread,
      );

  @override
  void didUpdateWidget(covariant _ChatTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_displayedValues(oldWidget.chat, oldWidget.isSelf) !=
            _displayedValues(widget.chat, widget.isSelf) ||
        oldWidget.pinned != widget.pinned ||
        oldWidget.favorite != widget.favorite) {
      _row = _buildRow(widget.chat, widget.isSelf);
    }
  }

  @override
  Widget build(BuildContext context) => _row;

  Widget _buildRow(V2ChatSummary chat, bool isSelf) =>
      Consumer(builder: (context, ref, _) {
        final profile = isSelf
            ? null
            : ref.watch(publicProfileProvider(chat.peer)).valueOrNull;
        final title = isSelf
            ? 'Избранное'
            : profile?.name.isNotEmpty == true
                ? profile!.name
                : '@${chat.peer}';
        final preview = chat.lastText == null
            ? (isSelf ? 'Ваши личные заметки' : 'Нет сообщений')
            : chat.lastMine && !isSelf
                ? 'Вы: ${chat.lastText}'
                : chat.lastText!;
        return ShadeChatRow(
          connection: isSelf
              ? null
              : ref.watch(v2ChatConnectionsProvider
                  .select((value) => value[chat.peer])),
          title: title,
          preview: preview,
          time: chat.lastAt,
          status: chat.lastMine ? chat.lastStatus : null,
          mediaMime: chat.lastMediaMime,
          thumbnailKey: chat.thumbnailRef,
          loadThumbnail: chat.loadThumbnail,
          unreadCount: isSelf ? 0 : chat.unread,
          confirmed: chat.confirmed,
          pinned: widget.pinned,
          favorite: widget.favorite,
          onAction: widget.onAction,
          typingUntil: isSelf
              ? null
              : ref.watch(_chatTypingProvider(chat.peer)).valueOrNull,
          avatar: AvatarView(
            name: title,
            size: ShadeChatRow.avatarSize,
            saved: isSelf,
            image: profile?.image,
            frame: profile?.frame ?? AvatarFrame.none,
          ),
          onOpen: () => widget.onOpen(chat.peer),
        );
      });
}

final _chatTypingProvider = StreamProvider.autoDispose.family<int, String>(
  (ref, peer) => ref
      .watch(v2SyncProvider)!
      .typing
      .where((event) => event.account == peer)
      .map((event) => event.until),
);
