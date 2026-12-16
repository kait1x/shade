/// Widget-тесты native v2 UI на fake sync-сервисе плюс интеграционный тест
/// offline-очереди на РЕАЛЬНЫХ V2Store (SQLCipher ffi) + V2ChatRepository +
/// scripted transport: идемпотентный повтор тем же ciphertext/ID, статусы
/// queued/blocked/sent, отсутствие дублей после повторных sync-циклов.
library;

import 'package:shade/core/data/chat_connections.dart';
import 'package:shade/core/widgets/shade_connection.dart';
import 'package:shade/features/v2/presentation/v2_social.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fast_rsa/fast_rsa.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/database/database_service.dart';
import 'package:shade/core/services/crypto_service.dart';
import 'package:shade/core/services/device_v2/crypto.dart';
import 'package:shade/core/services/device_v2/protocol.dart';
import 'package:shade/core/services/device_v2/repository.dart';
import 'package:shade/core/services/device_v2/store.dart';
import 'package:shade/core/services/device_v2/transport.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/avatar_view.dart';
import 'package:shade/core/widgets/shade_logo.dart';
import 'package:shade/core/widgets/shade_tab_dock.dart';
import 'package:shade/core/services/device_v2/payload.dart';
import 'package:shade/features/chats/presentation/widgets/chat_location_map.dart';
import 'package:shade/features/chats/presentation/widgets/typing_message.dart';
import 'package:shade/features/v2/presentation/v2_chat_screen.dart';
import 'package:shade/features/v2/presentation/v2_chats_screen.dart';
import 'package:shade/features/v2/presentation/v2_connect_screen.dart';
import 'package:shade/features/v2/presentation/v2_devices_screen.dart';
import 'package:shade/features/v2/presentation/v2_profile_screen.dart';
import 'package:shade/features/v2/presentation/v2_providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Fake поверх UI-контракта V2SyncService (как FakeBackend в alpha-тестах).
class FakeSync implements V2SyncService {
  @override
  final String account;
  FakeSync({this.account = 'native_android'});

  final _changes = StreamController<void>.broadcast();
  final _typing = StreamController<V2TypingEvent>.broadcast();
  final _presence = StreamController<V2PresenceEvent>.broadcast();

  List<V2ChatSummary> chatList = [];
  Map<String, List<V2MessageView>> conversations = {};
  V2ProfileView? profileView;
  List<V2DeviceView> deviceList = [];

  String? chatsError;
  String? conversationError;
  String? devicesError;
  String? sendError;
  Future<void>? sendGate;
  bool queueSends = false;
  bool blocked = false;

  final sent = <String>[];
  final sentReplies = <Map<String, dynamic>?>[];
  final deleted = <String>[];
  final retracted = <String>[];
  final readRefs = <String>[];
  final watched = <String>[];
  final typingSent = <String>[];
  final confirmed = <String>[];
  bool devicesRefreshed = false;
  bool started = false;
  int syncCalls = 0;

  void emit() => _changes.add(null);
  void typingEvent(String account, int until) =>
      _typing.add(V2TypingEvent(account, until));
  void presenceEvent(String account, bool online) =>
      _presence.add(V2PresenceEvent(account, online));

  /// Сеть появилась: queued-записи принимаются ТЕМ ЖЕ ref (без дублей).
  void acceptQueued() {
    for (final key in conversations.keys.toList()) {
      conversations[key] = [
        for (final m in conversations[key]!)
          m.status == 'queued'
              ? V2MessageView(
                  ref: m.ref,
                  peer: m.peer,
                  mine: m.mine,
                  createdAt: m.createdAt,
                  text: m.text,
                  reply: m.reply,
                  isImage: m.isImage,
                  imageData: m.imageData,
                  status: 'sent')
              : m
      ];
    }
    emit();
  }

  @override
  bool get syncing => false;
  @override
  String? get lastError => null;
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<V2TypingEvent> get typing => _typing.stream;
  @override
  Stream<V2PresenceEvent> get presence => _presence.stream;

  @override
  void start() => started = true;
  @override
  Future<void> syncNow() async => syncCalls++;

  @override
  Future<List<V2ChatSummary>> chats() async {
    if (chatsError != null) throw StateError(chatsError!);
    return chatList;
  }

  @override
  Future<List<V2MessageView>> conversation(String peer) async {
    if (conversationError != null) throw StateError(conversationError!);
    return conversations[peer] ?? [];
  }

  @override
  Future<String> send(String peer, String text,
      {Map<String, dynamic>? reply}) async {
    if (sendError != null) throw StateError(sendError!);
    sent.add(text);
    sentReplies.add(reply);
    final id = 'sent${sent.length}';
    if (sendGate case final gate?) await gate;
    (conversations[peer] ??= []).add(V2MessageView(
        ref: '$account:primary:$id',
        peer: peer,
        mine: true,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        text: text,
        reply: reply,
        status: queueSends ? 'queued' : 'sent'));
    emit();
    return id;
  }

  @override
  Future<void> sendImage(String peer, List<int> bytes,
      {String mime = 'image/jpeg'}) async {
    attachments.add((mime: mime, bytes: bytes));
  }

  final attachments = <({String mime, List<int> bytes})>[];
  @override
  Future<void> confirmContact(String peer, String? genesisDigest) async =>
      confirmed.add('$peer:$genesisDigest');
  @override
  Future<bool> peerUpgradeBlocked(String peer) async => blocked;
  @override
  Future<void> markRead(List<String> refs) async => readRefs.addAll(refs);
  @override
  Future<void> deleteLocal(String ref) async {
    deleted.add(ref);
    for (final list in conversations.values) {
      list.removeWhere((m) => m.ref == ref);
    }
    emit();
  }

  @override
  Future<void> retract(String ref) async {
    retracted.add(ref);
    for (final key in conversations.keys.toList()) {
      conversations[key] = [
        for (final m in conversations[key]!)
          m.ref == ref
              ? V2MessageView(
                  ref: m.ref,
                  peer: m.peer,
                  mine: m.mine,
                  createdAt: m.createdAt,
                  text: m.text,
                  status: 'retracted')
              : m
      ];
    }
    emit();
  }

  @override
  void watch(String peer) => watched.add(peer);
  @override
  void unwatch(String peer) => watched.remove(peer);
  @override
  void sendTyping(String peer) => typingSent.add(peer);

  @override
  Future<V2ProfileView?> profile() async => profileView;
  @override
  Future<List<V2DeviceView>> devices({bool refresh = false}) async {
    if (devicesError != null) throw StateError(devicesError!);
    if (refresh) devicesRefreshed = true;
    return deviceList;
  }

  @override
  void dispose() {
    _changes.close();
    _typing.close();
    _presence.close();
  }
}

class _DraftNavigation extends StatelessWidget {
  const _DraftNavigation();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(
          children: [
            for (final peer in ['bob', 'clara'])
              TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => V2ChatScreen(peer: peer)),
                ),
                child: Text('Open $peer'),
              ),
          ],
        ),
      );
}

Widget _wrap(FakeSync sync, Widget home) => ProviderScope(
    overrides: [v2SyncProvider.overrideWithValue(sync)],
    child: MaterialApp(theme: buildShadeTheme(), home: home));

/// Scripted transport: send записывает КАЖДУЮ попытку (включая offline),
/// остальные операции пустые — реальный repository/store работают полностью.
class _ScriptedTransport extends AlphaTransport {
  _ScriptedTransport(CryptoService crypto)
      : super('https://alpha.invalid', crypto);

  String mode = 'offline'; // offline | accept | blocked
  final List<Map<String, dynamic>> sent = [];

  /// Программируемый каталог для онлайн-верификации контакта.
  Map<String, dynamic>? directoryResult;

  /// Программируемая status-проекция (ack/read устройств собеседника).
  Map<String, dynamic> statusResult = {};

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> message,
      {required String privateKey}) async {
    sent.add(jsonDecode(jsonEncode(message)) as Map<String, dynamic>);
    if (mode == 'offline') throw const SocketException('нет сети');
    if (mode == 'blocked') {
      throw AlphaTransportException(409, 'peer_upgrade_required');
    }
    return {'accepted': true};
  }

  @override
  Future<List<dynamic>> fetch(
          {required String account,
          required String id,
          required String privateKey}) async =>
      [];
  @override
  Future<Map<String, dynamic>> ack(List<String> refs,
          {required String account,
          required String id,
          required String privateKey}) async =>
      {};
  @override
  Future<Map<String, dynamic>> status(List<String> refs,
          {required String account,
          required String id,
          required String privateKey}) async =>
      statusResult;
  @override
  Future<Map<String, dynamic>> read(List<String> refs,
          {required String account,
          required String id,
          required String privateKey}) async =>
      {};
  @override
  Future<List<dynamic>> retractions(
          {int since = 0,
          required String account,
          required String id,
          required String privateKey}) async =>
      [];
  @override
  Future<List<dynamic>> legacyInbox(
          {required String account,
          required String id,
          required String privateKey}) async =>
      [];
  @override
  Future<Map<String, dynamic>> legacyAck(List<String> ids,
          {required String account,
          required String id,
          required String privateKey}) async =>
      {};
  @override
  Future<Map<String, dynamic>> directory(String targetAccount,
          {required String account,
          required String id,
          required String privateKey}) async {
    if (mode != 'offline' && directoryResult != null) return directoryResult!;
    throw const SocketException('нет сети');
  }
  @override
  Future<Map<String, dynamic>> install(Map<String, dynamic> manifest,
          {List<dynamic> proofs = const [],
          Map<String, dynamic>? genesis,
          required String account,
          required String id,
          required String privateKey}) async =>
      throw const SocketException('нет сети');
  @override
  Future<void> connectSocket(
          {required String account,
          required String id,
          required String privateKey}) async {}
}

class _ReadySession extends V2SessionNotifier {
  _ReadySession(super.ref);

  @override
  Future<void> restore() async {
    state = const V2SessionState(status: V2SessionStatus.ready);
  }
}

void main() {
  testWidgets('Android restores a separate draft after popping each chat',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final sync = FakeSync();
    addTearDown(sync.dispose);
    await tester.pumpWidget(_wrap(sync, const _DraftNavigation()));
    final field = find.byKey(const Key('message-field'));
    Future<void> open(String peer) async {
      await tester.tap(find.text('Open $peer'));
      await tester.pumpAndSettle();
    }

    String draft() => tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)))
        .controller.text;
    await open('bob');
    await tester.enterText(field, 'Для Боба');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open('clara');
    expect(draft(), isEmpty);
    await tester.enterText(field, 'Для Клары');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open('bob');
    expect(draft(), 'Для Боба');
    await tester.tap(find.byKey(const Key('send-message')));
    await tester.pumpAndSettle();
    expect(sync.sent, ['Для Боба']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open('bob');
    expect(draft(), isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open('clara');
    expect(draft(), 'Для Клары');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
      'Android conversation search jumps both ways and restores the chat',
      (tester) async {
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(360, 640);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetViewInsets);
    final sync = FakeSync();
    addTearDown(sync.dispose);
    final history = List.generate(600, (i) {
      final mine = i.isEven;
      return V2MessageView(
        ref: 'id:$i',
        peer: 'bob',
        mine: mine,
        createdAt: 1700000000000 + i * 3600000,
        text: i == 7 || i == 284
            ? 'Маяк $i'
            : 'Строка $i\n${'абзац ' * (i % 16)}',
        status: mine ? 'sent' : 'received',
      );
    });
    sync.conversations['bob'] = history;
    await tester.pumpWidget(_wrap(sync, const _DraftNavigation()));
    await tester.tap(find.text('Open bob'));
    await tester.pumpAndSettle();
    final composer = find.byKey(const Key('message-field'));
    final normal = find.byKey(const PageStorageKey('v2-messages-bob'));
    final controller = tester.widget<ListView>(normal).controller!;
    controller.jumpTo(450);
    await tester.pumpAndSettle();
    final latest = find.byKey(const Key('jump-to-latest'));
    expect(latest, findsOneWidget);
    await tester.enterText(composer, 'Черновик');
    await tester.pumpAndSettle();
    final reads = sync.readRefs.toList();
    final typing = sync.typingSent.toList();
    final offset = controller.offset;

    await tester.tap(find.byTooltip('Поиск в переписке'));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('conversation-search-field'));
    view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.enterText(field, 'маяк');
    await tester.pumpAndSettle();
    final hit = find.byKey(const ValueKey('conversation-search-hit'));
    final results = find.byKey(const ValueKey('conversation-search-history'));
    void expectSelected(String text) {
      final target = find.descendant(of: hit, matching: find.text(text));
      expect(target, findsOneWidget);
      final y = tester.getCenter(target).dy;
      expect(y, greaterThan(tester.getTopLeft(results).dy));
      expect(y, lessThan(tester.getBottomLeft(results).dy));
      expect(normal, findsNothing);
      expect(latest, findsNothing);
      expect(composer, findsNothing);
      expect(find.byKey(const Key('message-field'), skipOffstage: false),
          findsOneWidget);
      expect(controller.offset, offset);
    }

    expect(find.text('1 из 2'), findsOneWidget);
    expectSelected('Маяк 284');
    await tester.tap(find.byTooltip('Старее'));
    await tester.pumpAndSettle();
    expect(find.text('2 из 2'), findsOneWidget);
    expectSelected('Маяк 7');
    await tester.tap(find.byTooltip('Новее'));
    await tester.pumpAndSettle();
    expectSelected('Маяк 284');
    expect(sync.readRefs, reads);
    expect(sync.typingSent, typing);
    expect(sync.sent, isEmpty);
    expect(sync.syncCalls, 0);

    // An outgoing message from another device must not scroll the hidden list.
    sync.conversations['bob'] = [
      ...history,
      const V2MessageView(
          ref: 'other',
          peer: 'bob',
          mine: true,
          createdAt: 1710000000000,
          text: 'Новое',
          status: 'sent'),
    ];
    sync.emit();
    await tester.pumpAndSettle();
    expectSelected('Маяк 284');
    view.resetViewInsets();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(hit, findsNothing);
    expect(normal, findsOneWidget);
    expect(controller.offset, offset);
    expect(find.text('Черновик'), findsOneWidget);
    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    expect(find.text('Новое'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open bob'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android conversation search excludes non-text and revoked data',
      (tester) async {
    final sync = FakeSync();
    addTearDown(sync.dispose);
    V2MessageView row(String ref,
            {String text = 'Геопозиция',
            String status = 'received',
            String? mime,
            bool image = false,
            bool pending = false}) =>
        V2MessageView(
            ref: ref,
            peer: 'bob',
            mine: false,
            createdAt: 1700000000000,
            text: text,
            status: status,
            mediaMime: mime,
            isImage: image,
            mediaPending: pending);
    sync.conversations['bob'] = [
      row('revoked', status: 'retracted'),
      row('image', image: true),
      row('pending', pending: true),
      row('voice', mime: 'audio/mp4'),
      row('location', text: '📍 Геопозиция\n12.34567, 45.67890'),
      row('ordinary', text: 'Геопозиция в тексте'),
    ];
    await tester.pumpWidget(_wrap(sync, const V2ChatScreen(peer: 'bob')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Поиск в переписке'));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('conversation-search-field'));
    await tester.enterText(field, 'геопозиция');
    await tester.pumpAndSettle();
    expect(find.text('1 из 1'), findsOneWidget);
    final hit = find.byKey(const ValueKey('conversation-search-hit'));
    expect(find.descendant(of: hit, matching: find.text('Геопозиция в тексте')),
        findsOneWidget);
    await sync.retract('ordinary');
    await tester.pumpAndSettle();
    expect(hit, findsNothing);
    expect(find.text('Ничего не найдено'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть поиск'));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('нижние вкладки сохраняют поиск, открывают профиль и настройки',
      (tester) async {
    final sync = FakeSync();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        v2SessionProvider.overrideWith(_ReadySession.new),
        v2SyncProvider.overrideWithValue(sync),
      ],
      child: Consumer(builder: (context, ref, _) => MaterialApp.router(
        routerConfig: ref.watch(v2RouterProvider),
      )),
    ));
    await tester.pumpAndSettle();

    Finder tab(String label) => find.descendant(
      of: find.byType(ShadeTabDock),
      matching: find.text(label),
    );
    expect(tester.getBottomLeft(find.byKey(const ValueKey('v2-compose'))).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(ShadeTabDock)).dy));
    final search = find.byKey(const Key('v2-chat-search'));
    await tester.enterText(search, 'избранное');
    await tester.tap(tab('Профиль'));
    await tester.pumpAndSettle();
    expect(find.byType(V2ProfileScreen), findsOneWidget);

    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Устройства'));
    await tester.pumpAndSettle();
    expect(find.byType(V2DevicesScreen), findsOneWidget);
    expect(find.byType(ShadeTabDock), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(tab('Поиск'));
    await tester.pumpAndSettle();
    expect(find.text('Глобальный поиск в разработке'), findsOneWidget);
    await tester.tap(tab('События'));
    await tester.pumpAndSettle();
    expect(find.text('Социальные события в разработке'), findsOneWidget);
    await tester.tap(tab('Чаты'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller?.text ??
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'избранное');
  });

  testWidgets('header compose and overlay dock preserve the last chat',
      (tester) async {
    final view = tester.view;
    view.devicePixelRatio = 2;
    view.physicalSize = const Size(640, 1260);
    view.padding = const FakeViewPadding(top: 48, bottom: 48);
    view.viewPadding = view.padding;
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetPadding);
    addTearDown(view.resetViewPadding);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final sync = FakeSync()
      ..chatList = [
        for (var i = 0; i < 96; i++)
          V2ChatSummary(
            peer: 'long_display_name_for_chat_row_$i',
            confirmed: true,
            lastAt: 1700000000000,
            lastText: 'Длинное сообщение в строке чата ' * 5,
            unread: i == 0 ? 123 : 0,
          ),
      ];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        v2SessionProvider.overrideWith(_ReadySession.new),
        v2SyncProvider.overrideWithValue(sync),
      ],
      child: Consumer(
          builder: (context, ref, _) => MaterialApp.router(
                routerConfig: ref.watch(v2RouterProvider),
                theme: buildShadeTheme(),
              )),
    ));
    await tester.pumpAndSettle();

    expect(Theme.of(tester.element(find.byType(V2ChatsScreen))).brightness,
        Brightness.dark);
    final button = find.byKey(const ValueKey('v2-compose'));
    final scroll = find.byKey(const PageStorageKey('v2-chats-scroll'));
    final dock = find.byType(ShadeTabDock);
    expect(tester.getSize(button), const Size(48, 48));
    expect(find.descendant(
        of: find.byType(SliverAppBar), matching: button), findsOneWidget);
    expect(tester.getBottomLeft(button).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('v2-chat-search'))).dy));
    final initialButton = tester.getRect(button);
    expect(tester.getBottomLeft(scroll).dy,
        greaterThan(tester.getTopLeft(find.byType(ShadeTabDock)).dy));
    expect(tester.getBottomLeft(button).dy, lessThan(tester.getCenter(scroll).dy));
    expect(
        tester.getBottomLeft(button).dy, lessThan(tester.getTopLeft(dock).dy));
    expect(tester.getBottomLeft(dock).dy, lessThanOrEqualTo(630));

    final targets = find.descendant(of: dock, matching: find.byType(InkWell));
    expect(targets, findsNWidgets(5));
    expect(find.text('Лента'), findsOneWidget);
    for (final element in targets.evaluate()) {
      final size = (element.renderObject! as RenderBox).size;
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    expect(find.text('99+'), findsOneWidget);
    final first = find.byKey(const ValueKey('long_display_name_for_chat_row_0'));
    final avatar = find.descendant(of: first, matching: find.byType(AvatarView));
    expect(tester.getSize(avatar), const Size.square(46));
    expect(find.byKey(const ValueKey('long_display_name_for_chat_row_95')),
        findsNothing);

    await tester.drag(scroll, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(tester.getRect(button), initialButton);
    final bottomPeer =
        find.byKey(const ValueKey('long_display_name_for_chat_row_95'));
    await tester.scrollUntilVisible(bottomPeer, 430,
        scrollable: find
            .descendant(of: scroll, matching: find.byType(Scrollable))
            .first);
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(bottomPeer).dy,
        greaterThanOrEqualTo(tester.getTopLeft(scroll).dy));
    expect(tester.getBottomLeft(bottomPeer).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(ShadeTabDock)).dy - 16));
    expect(bottomPeer.hitTestable(), findsOneWidget);

    // A taller system navigation inset must keep the last chat in view.
    view.padding = const FakeViewPadding(top: 48, bottom: 112);
    view.viewPadding = view.padding;
    await tester.pumpAndSettle();
    expect(position.extentAfter, 0);
    expect(bottomPeer.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(bottomPeer).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(ShadeTabDock)).dy - 16));
    expect(tester.getBottomLeft(button).dy, lessThan(tester.getTopLeft(dock).dy));
    expect(tester.getBottomLeft(targets.first).dy,
        lessThanOrEqualTo(630 - 56));
    await tester.drag(scroll, const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(tester.getSize(button), const Size(48, 48));
    final previousOffset = position.pixels;
    expect(position.extentAfter, greaterThan(0));
    view.padding = const FakeViewPadding(top: 48, bottom: 144);
    view.viewPadding = view.padding;
    await tester.pumpAndSettle();
    expect(position.pixels, previousOffset);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chat search and dock respect the open keyboard', (tester) async {
    final view = tester.view;
    view.physicalSize = const Size(320, 600);
    view.devicePixelRatio = 1;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetViewInsets);
    final sync = FakeSync();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        v2SessionProvider.overrideWith(_ReadySession.new),
        v2SyncProvider.overrideWithValue(sync),
      ],
      child: Consumer(
          builder: (context, ref, _) => MaterialApp.router(
                routerConfig: ref.watch(v2RouterProvider),
                theme: buildShadeTheme(),
              )),
    ));
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('v2-chat-search'));
    expect(search, findsOneWidget);
    await tester.enterText(search, 'фрагмент');
    view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(find.byType(ShadeTabDock), findsNothing);
    expect(find.byKey(const ValueKey('v2-compose')), findsNothing);
    expect(search.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byType(ShadeTabDock), findsOneWidget);
    await tester.tap(find.byTooltip('Очистить поиск'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller?.text, isEmpty);
    final compose = find.byTooltip('Новый чат');
    expect(compose.hitTestable(), findsOneWidget);
    await tester.tap(compose);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new-chat-account')), findsOneWidget);
  });

  testWidgets('sync updates leave unchanged chat row contents mounted',
      (tester) async {
    final sync = FakeSync()
      ..chatList = [
        const V2ChatSummary(
            peer: 'peer_one', confirmed: true, lastText: 'Первое'),
        const V2ChatSummary(
            peer: 'peer_two', confirmed: true, lastText: 'Второе'),
      ];
    await tester.pumpWidget(_wrap(sync, const V2ChatsScreen()));
    await tester.pumpAndSettle();
    final avatar = find.descendant(
      of: find.byKey(const ValueKey('peer_one')),
      matching: find.byType(AvatarView),
    );
    final before = tester.widget(avatar);
    final unchanged = sync.chatList.first.lastText;
    sync.chatList = [
      const V2ChatSummary(peer: 'peer_two', confirmed: true, lastText: 'Новое'),
      V2ChatSummary(peer: 'peer_one', confirmed: true, lastText: unchanged),
    ];
    sync.emit();
    await tester.pumpAndSettle();
    expect(find.text('Новое'), findsOneWidget);
    expect(tester.widget(avatar), same(before));
  });

  for (final scale in [1.0, 1.3, 1.5, 2.0]) {
    testWidgets('Balanced Glass fits a 320 px screen at text scale $scale',
        (tester) async {
      final view = tester.view;
      view.physicalSize = const Size(320, 680);
      view.devicePixelRatio = 1;
      view.padding = const FakeViewPadding(top: 24, bottom: 24);
      view.viewPadding = view.padding;
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.resetDevicePixelRatio);
      addTearDown(view.resetPadding);
      addTearDown(view.resetViewPadding);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final now = DateTime.now();
      final timestamp = DateTime(now.year, now.month, now.day, 14, 42);
      final sync = FakeSync()
        ..chatList = [
          V2ChatSummary(
            peer: 'an_unusually_long_handle',
            confirmed: true,
            lastAt: timestamp.millisecondsSinceEpoch,
            lastText: 'Длинное сообщение в переписке ' * 3,
            unread: 126,
          ),
        ];
      final reducedMotion = scale == 2.0;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          v2SessionProvider.overrideWith(_ReadySession.new),
          v2SyncProvider.overrideWithValue(sync),
        ],
        child: Consumer(
            builder: (context, ref, _) => MaterialApp.router(
                  routerConfig: ref.watch(v2RouterProvider),
                  theme: buildShadeTheme(),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(disableAnimations: reducedMotion),
                    child: child!,
                  ),
                )),
      ));
      await tester.pumpAndSettle();

      final dock = find.byType(ShadeTabDock);
      expect(find.descendant(of: dock, matching: find.byType(BackdropFilter)), findsOneWidget);
      expect(find.descendant(of: dock, matching: find.byType(ClipRRect)),
          findsOneWidget);

      final name = tester.getRect(find.text('@an_unusually_long_handle'));
      final time = tester.getRect(find.text('14:42'));
      expect(name.right, lessThan(time.left));
      expect(find.text('99+'), findsOneWidget);
      for (final label in ['Лента', 'Поиск', 'Чаты', 'События', 'Профиль']) {
        final target = find.descendant(of: dock, matching: find.text(label));
        expect(tester.widget<Text>(target).maxLines, 1);
        final ink = find.ancestor(of: target, matching: find.byType(InkWell));
        expect(tester.getSize(ink).height, greaterThanOrEqualTo(48));
        expect(tester.getRect(ink).contains(tester.getCenter(target)), isTrue);
      }

      final search = find.byKey(const Key('v2-chat-search'));
      final before = tester.getSize(search);
      await tester.tap(search);
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.getSize(search), before);
      FocusManager.instance.primaryFocus?.unfocus();

      final mark = find.byKey(const ValueKey('shade-dock-selection'));
      final selection = tester.widget<AnimatedAlign>(mark);
      expect(selection.duration,
          reducedMotion ? Duration.zero : const Duration(milliseconds: 220));
      await tester
          .tap(find.descendant(of: dock, matching: find.text('Поиск')));
      // Sample both common animation tick intervals. These are logic/layout
      // checks, not measurements of device refresh rates.
      final tick = Duration(microseconds: scale <= 1.3 ? 16667 : 8333);
      for (var i = 0; i < 28; i++) {
        await tester.pump(tick);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
      expect(tester.widget<ShadeTabDock>(dock).selectedIndex, 1);
      final alignment = tester
          .widget<AnimatedAlign>(mark).alignment.resolve(TextDirection.ltr);
      expect(alignment.x, closeTo(-.5, .000001));
      expect(alignment.y, 0);
    });
  }

  testWidgets('v2 welcome uses the full height of a tall phone', (tester) async {
    final view = tester.view;
    view.physicalSize = const Size(393, 920);
    view.devicePixelRatio = 1;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    await tester.pumpWidget(_wrap(FakeSync(), const V2ConnectScreen()));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('shade')).top, lessThan(90));
    expect(tester.getRect(find.text('Как используется Google-аккаунт')).bottom, greaterThan(820));
    expect(find.widgetWithText(FilledButton, 'Продолжить с Google').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branded v2 welcome fits a narrow phone and needs no form fields',
      (tester) async {
    final view = tester.view;
    view.physicalSize = const Size(320, 640);
    view.devicePixelRatio = 1;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    await tester.pumpWidget(_wrap(FakeSync(), const V2ConnectScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Свои люди.\nЛичные разговоры.'), findsOneWidget);
    expect(find.byType(ShadeLogo), findsNWidgets(2));
    final google = find.widgetWithText(FilledButton, 'Продолжить с Google');
    expect(google, findsOneWidget);
    expect(tester.getRect(google).bottom, lessThan(640));
    expect(find.text('Восстановить доступ'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final now = DateTime.now().millisecondsSinceEpoch;

  testWidgets('список чатов: избранное, статусы и локальный поиск',
      (tester) async {
    final sync = FakeSync()
      ..chatList = [
        V2ChatSummary(
            peer: 'native_android',
            confirmed: true,
            lastAt: now,
            lastText: 'заметка себе',
            lastMine: true,
            lastStatus: 'sent'),
        V2ChatSummary(
            peer: 'native_web',
            confirmed: true,
            lastAt: now - 1000,
            lastText: 'привет с Web',
            lastStatus: 'received'),
        V2ChatSummary(
            peer: 'queued_peer',
            confirmed: true,
            lastAt: now - 2000,
            lastText: 'ждёт сети',
            lastMine: true,
            lastStatus: 'queued',
            pendingCount: 1),
      ];
    await tester.pumpWidget(_wrap(sync, const V2ChatsScreen()));
    await tester.pumpAndSettle();

    expect(find.descendant(of: find.byKey(const ValueKey('native_android')), matching: find.text('Избранное')), findsOneWidget);
    expect(find.text('@native_web'), findsOneWidget);
    expect(find.text('@queued_peer'), findsOneWidget);
    expect(find.text('Вы: ждёт сети'), findsOneWidget);
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
    expect(find.byIcon(Icons.done_rounded), findsOneWidget);

    sync._typing.add(V2TypingEvent('native_web',
        DateTime.now().millisecondsSinceEpoch + 3000));
    await tester.pumpAndSettle();
    expect(find.text('Печатает…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Печатает…'), findsNothing);

    // Локальный поиск по аккаунту.
    await tester.enterText(find.byKey(const Key('v2-chat-search')), 'web');
    await tester.pumpAndSettle();
    expect(find.text('@native_web'), findsOneWidget);
    expect(find.text('@queued_peer'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('native_android')), matching: find.text('Избранное')), findsNothing);

    await tester.enterText(find.byKey(const Key('v2-chat-search')), 'привет');
    await tester.pumpAndSettle();
    expect(find.text('@native_web'), findsOneWidget);
    expect(find.text('@queued_peer'), findsNothing);
    await tester.enterText(find.byKey(const Key('v2-chat-search')), '');
    final peer = find.byKey(const ValueKey('native_web'));
    await tester.longPress(peer);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Добавить в избранные'));
    await tester.pumpAndSettle();
    expect(find.text('@native_web'), findsOneWidget);
    expect(find.text('@queued_peer'), findsOneWidget);
    expect(find.text('Избранные'), findsNothing);
    expect(find.text('Избранное'), findsOneWidget);
    expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);
    // «Избранное» ищется по названию.
    await tester.enterText(find.byKey(const Key('v2-chat-search')), 'избран');
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('native_android')), matching: find.text('Избранное')), findsOneWidget);
    expect(find.text('@native_web'), findsNothing);

    // Пустой результат поиска — честное состояние.
    await tester.enterText(
        find.byKey(const Key('v2-chat-search')), 'нет_такого');
    await tester.pumpAndSettle();
    expect(find.text('Ничего не найдено'), findsOneWidget);
  });

  testWidgets('Android chat rows update the connection on a new projection',
      (tester) async {
    final sync = FakeSync()..chatList = [
      const V2ChatSummary(peer: 'native_web', confirmed: true, lastText: 'Привет'),
    ];
    addTearDown(sync.dispose);
    var days = 3;
    late ChatConnections connections;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        v2SyncProvider.overrideWithValue(sync),
        v2ChatConnectionsProvider.overrideWith((ref) =>
          connections = ChatConnections(() async => {'serverTime': 20000 * 86400000, 'connections': {'native_web': {
            'days': days, 'record': 7, 'stage': days == 0 ? 0 : 1, 'lastDay': 20000,
          }}})..setAccount(sync.account)),
      ],
      child: const MaterialApp(home: V2ChatsScreen()),
    ));
    await tester.pumpAndSettle();
    final badge = find.byType(ShadeConnectionBadge);
    expect(badge, findsOneWidget);
    expect(tester.widget<ShadeConnectionBadge>(badge).value?.days, 3);
    days = 0;
    await connections.refresh();
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('список чатов: empty и error с повтором', (tester) async {
    final empty = FakeSync();
    await tester.pumpWidget(_wrap(empty, const V2ChatsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Начните разговор'), findsOneWidget);

    final failing = FakeSync()..chatsError = 'сеть недоступна';
    await tester.pumpWidget(_wrap(failing, const V2ChatsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось открыть чаты'), findsOneWidget);

    failing.chatsError = null;
    failing.chatList = [
      const V2ChatSummary(peer: 'native_android', confirmed: true)
    ];
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('native_android')), matching: find.text('Избранное')), findsOneWidget);
    expect(find.text('Ваши личные заметки'), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 600.0]) {
    testWidgets('компоновка переписки и клавиатуры при ширине $width dp', (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.physicalSize = Size(width, 844);
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.resetDevicePixelRatio);
      addTearDown(view.resetViewInsets);
      tester.platformDispatcher.textScaleFactorTestValue = width == 320 ? 1.5 : 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final bytes = (await rootBundle.load('assets/stickers/flowers.png')).buffer.asUint8List();
      final sync = FakeSync();
      const long = 'Давай встретимся у входа. На месте решим, куда пойти дальше.';
      final start = DateTime(2026, 12, 3, 14, 30);
      V2MessageView message(int index, String text, {bool mine = false, bool photo = false}) =>
          V2MessageView(ref: 'layout-$index', peer: 'nastik', mine: mine,
              text: text, createdAt: start.add(Duration(minutes: index)).millisecondsSinceEpoch,
              isImage: photo, imageData: photo ? bytes : null, status: mine ? 'read' : 'received');
      sync.conversations['nastik'] = [
        message(0, 'Привет!'), message(1, 'Посмотри, что нашла'),
        message(2, '', photo: true), message(3, long, mine: true),
        message(4, 'До встречи!', mine: true), message(5, 'Договорились'),
      ];
      final capturePath = Platform.environment['SHADE_CHAT_CAPTURE'];
      final capture = capturePath != null && width == 390;
      if (capture) {
        await tester.runAsync(() async {
          await (FontLoader('Roboto')
                ..addFont(rootBundle.load('fonts/Roboto/Roboto-Regular.ttf'))
                ..addFont(rootBundle.load('fonts/Roboto/Roboto-Bold.ttf'))).load();
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
        });
      }
      const boundary = Key('conversation-capture');
      await tester.pumpWidget(_wrap(sync, const RepaintBoundary(key: boundary, child: V2ChatScreen(peer: 'nastik'))));
      await tester.pumpAndSettle();
      expect(find.text('Личная переписка'), findsNothing);
      final field = find.byKey(const Key('message-field'));
      if (width != 320) {
        expect(tester.getSize(field).height, inInclusiveRange(44, 48));
      }
      Finder row(int index) => find.byKey(ValueKey('layout-$index'));
      Rect surface(int index) => tester.getRect(find.descendant(
        of: row(index), matching: find.byWidgetPredicate((w) =>
            w is DecoratedBox && w.decoration is BoxDecoration &&
            [const Color(0xFFE8E8EA), ShadeColors.incomingBubble].contains((w.decoration as BoxDecoration).color)),
      ));
      final longBody = tester.getRect(find.text(long));
      final longTime = tester.getRect(find.descendant(of: row(3), matching: find.text('14:33')));
      final receipt = tester.getRect(find.descendant(of: row(3), matching: find.byIcon(Icons.done_all_rounded)));
      expect(longBody.overlaps(longTime), isFalse);
      expect(longBody.overlaps(receipt), isFalse);
      expect(surface(3).contains(receipt.center), isTrue);
      expect(surface(3).right - receipt.right, closeTo(11, 1));
      expect(surface(3).width, lessThanOrEqualTo(width * .8 + .1));
      expect(surface(4).top - surface(3).bottom, closeTo(3, .1));
      expect(surface(5).top - surface(4).bottom, closeTo(10, .1));
      expect(surface(5).left, closeTo(12, .1));
      expect(surface(4).right, closeTo(width - 12, .1));
      expect(find.descendant(of: row(2), matching: find.byType(Image)), findsOneWidget);
      final photo = find.descendant(of: row(2), matching: find.byType(Image));
      await tester.runAsync(() => precacheImage(tester.widget<Image>(photo).image, tester.element(photo)));
      await tester.pump();
      expect(tester.widget<RawImage>(find.descendant(of: photo, matching: find.byType(RawImage))).image, isNotNull);
      if (capture) {
        final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 2);
          try {
            final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            await File(capturePath).writeAsBytes(png.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      await tester.tap(field);
      view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.enterText(field, 'Первая строка\nВторая строка');
      await tester.pumpAndSettle();
      final send = find.byKey(const Key('send-message'));
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.getRect(send).bottom, lessThanOrEqualTo(544));
      expect(tester.getRect(row(5)).bottom, lessThanOrEqualTo(tester.getRect(field).top));
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(sync.sent.single, 'Первая строка\nВторая строка');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'Android composer sends a reaction, selected point and recorded voice',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final binary = tester.binding.defaultBinaryMessenger;
    const permissions =
        MethodChannel('flutter.baseflow.com/permissions/methods');
    const media = MethodChannel('com.shade.app/chat_media');
    final calls = <String>[];
    final bytes = Uint8List(500);
    binary.setMockMethodCallHandler(
        permissions,
        (call) async =>
            {for (final permission in call.arguments as List) permission: 1});
    binary.setMockMethodCallHandler(media, (call) async {
      calls.add(call.method);
      return call.method == 'voice.finish' ? bytes : null;
    });
    addTearDown(() {
      binary.setMockMethodCallHandler(permissions, null);
      binary.setMockMethodCallHandler(media, null);
    });
    final sync = FakeSync()
      ..conversations['native_web'] = [
        V2MessageView(
            ref: 'ref',
            peer: 'native_web',
            mine: false,
            createdAt: now,
            text: 'Привет',
            status: 'received'),
      ];
    await tester
        .pumpWidget(_wrap(sync, const V2ChatScreen(peer: 'native_web')));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Привет'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Поставить реакцию 🔥'));
    await tester.pumpAndSettle();
    expect(decodePayload(sync.sent.single)['reaction'],
        {'target': 'ref', 'emoji': '🔥'});

    await tester.tap(find.byTooltip('Прикрепить фото'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Геопозиция'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ChatLocationMap));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить точку'));
    await tester.pumpAndSettle();
    expect(chatCoordinates(sync.sent.last), (lat: 0.0, lon: 0.0));
    expect(calls, isNot(contains('location.get')));
    await tester.tap(find.text('Открыть карту'));
    await tester.pumpAndSettle();
    expect(calls, contains('location.open'));

    await tester.tap(find.byTooltip('Голосовое сообщение'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Начать запись'));
    await tester.pump(const Duration(seconds: 1));
    expect(calls, contains('voice.start'));
    await tester.tap(find.text('Остановить'));
    await tester.pumpAndSettle();
    expect(calls, contains('voice.finish'));
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    expect(sync.attachments.single.mime, 'audio/mp4');
    expect(sync.attachments.single.bytes, bytes);
    expect(tester.takeException(), isNull);
  });

  testWidgets('диалог: история, статусы, отправка, reply, typing/presence',
      (tester) async {
    final sync = FakeSync();
    sync.conversations['native_web'] = [
      V2MessageView(
          ref: 'native_web:webdev:in1',
          peer: 'native_web',
          mine: false,
          createdAt: now,
          text: 'привет с Web',
          reply: {'ref': 'r0', 'from': 'native_android', 'text': 'цитата'},
          status: 'received'),
      V2MessageView(
          ref: 'native_android:primary:out1',
          peer: 'native_web',
          mine: true,
          createdAt: now + 1,
          text: 'привет с Android',
          status: 'read'),
    ];
    await tester.pumpWidget(_wrap(sync, const V2ChatScreen(peer: 'native_web')));
    await tester.pumpAndSettle();

    expect(find.text('привет с Web'), findsOneWidget);
    expect(find.text('привет с Android'), findsOneWidget);
    expect(find.text('цитата'), findsOneWidget);
    // Read-статус: done_all; read-ACK и presence-watch ушли в sync.
    expect(find.byIcon(Icons.done_all_rounded), findsOneWidget);
    expect(sync.readRefs, contains('native_web:webdev:in1'));
    expect(sync.watched, contains('native_web'));

    // Отправка текста через переиспользованный MessageInput.
    await tester.enterText(find.byKey(const Key('message-field')), 'ответное');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('send-message')));
    await tester.pumpAndSettle();
    expect(sync.sent, ['ответное']);
    expect(find.text('ответное'), findsOneWidget);

    // Reply через long-press: панель цитаты и контракт {ref, from, text}.
    await tester.longPress(find.text('привет с Web'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ответить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('message-field')), 'с ответом');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('send-message')));
    await tester.pumpAndSettle();
    expect(sync.sentReplies.last, {
      'ref': 'native_web:webdev:in1',
      'from': 'native_web',
      'text': 'привет с Web'
    });

    // Typing-сигнал от MessageInput и входящий hint транспорта.
    await tester.enterText(find.byKey(const Key('message-field')), 'печатаю');
    await tester.pumpAndSettle();
    expect(sync.typingSent, contains('native_web'));
    sync.presenceEvent('native_web', true);
    await tester.pumpAndSettle();
    expect(find.text('в сети'), findsOneWidget);
    sync.typingEvent('native_web', DateTime.now().millisecondsSinceEpoch + 3000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(TypingMessage), findsOneWidget);
    expect(find.text('в сети'), findsOneWidget);
    // Hint истекает по until — индикатор гаснет сам.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byType(TypingMessage), findsNothing);
    expect(find.text('в сети'), findsOneWidget);
  });

  testWidgets('Android keeps a new quote while an earlier reply is sending',
      (tester) async {
    const peer = 'native_web';
    final firstAccepted = Completer<void>();
    final sync = FakeSync()..sendGate = firstAccepted.future;
    sync.conversations[peer] = [
      V2MessageView(
          ref: 'a', peer: peer, mine: false, createdAt: now,
          text: 'Первое сообщение', status: 'received'),
      V2MessageView(
          ref: 'b', peer: peer, mine: false, createdAt: now + 1,
          text: 'Второе сообщение', status: 'received'),
    ];
    await tester.pumpWidget(_wrap(sync, const V2ChatScreen(peer: peer)));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('message-field'));
    final cancel = find.byTooltip('Отменить ответ');
    final send = find.byKey(const Key('send-message'));
    Future<void> choose(String ref, String text) async {
      await tester.longPress(find.descendant(
          of: find.byKey(ValueKey(ref)), matching: find.text(text)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Ответить'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    }

    await choose('a', 'Первое сообщение');
    await tester.enterText(field, 'Первый ответ');
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(cancel, findsNothing);
    expect(find.text('Первый ответ'), findsOneWidget);
    await choose('a', 'Первое сообщение');
    await tester.tap(send);
    await tester.pump();
    expect(sync.sentReplies.single?['ref'], 'a');

    await choose('b', 'Второе сообщение');
    await tester.enterText(field, 'Второй ответ');
    firstAccepted.complete();
    await tester.pumpAndSettle();
    expect(cancel, findsOneWidget);
    expect(find.text('Второй ответ'), findsOneWidget);

    sync.sendGate = null;
    sync.sendError = 'нет сети';
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(cancel, findsOneWidget);
    expect(find.text('Второй ответ'), findsOneWidget);
    final notice = find.text(
        'Не удалось отправить. Текст сохранён — попробуйте ещё раз.');
    expect(notice, findsOneWidget);
    // Retry through the real button after the failure Snackbar clears it.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(send.hitTestable(), findsOneWidget);
    sync.sendError = null;
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sync.sentReplies.map((reply) => reply?['ref']), ['a', 'b']);
    expect(cancel, findsNothing);
  });

  testWidgets('диалог: offline-очередь — queued виден, принятие без дублей',
      (tester) async {
    final sync = FakeSync()..queueSends = true;
    await tester.pumpWidget(_wrap(sync, const V2ChatScreen(peer: 'native_web')));
    await tester.pumpAndSettle();
    expect(find.text('Начните разговор'), findsOneWidget);

    await tester.enterText(
        find.byKey(const Key('message-field')), 'offline сообщение');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('send-message')));
    await tester.pumpAndSettle();
    expect(find.text('offline сообщение'), findsOneWidget);
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);

    // Сеть появилась: ТОТ ЖЕ ref принимается, дубль не появляется.
    sync.acceptQueued();
    await tester.pumpAndSettle();
    expect(find.text('offline сообщение'), findsOneWidget);
    expect(find.byIcon(Icons.schedule_rounded), findsNothing);
    expect(find.byIcon(Icons.done_rounded), findsOneWidget);
  });

  testWidgets('диалог: сбой отправки сохраняет текст в поле ввода',
      (tester) async {
    final sync = FakeSync()..sendError = 'нет сети';
    await tester.pumpWidget(_wrap(sync, const V2ChatScreen(peer: 'native_web')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('message-field')), 'важный текст');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('send-message')));
    await tester.pumpAndSettle();
    final field =
        tester.widget<TextField>(find.byKey(const Key('message-field')));
    expect(field.controller!.text, 'важный текст');
    expect(sync.sent, isEmpty);
    expect(find.textContaining('Не удалось отправить'), findsOneWidget);
  });

  testWidgets('диалог: blocked-баннер, empty и error с повтором',
      (tester) async {
    final blockedSync = FakeSync()..blocked = true;
    await tester.pumpWidget(
        _wrap(blockedSync, const V2ChatScreen(peer: 'native_web')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Собеседник ещё не перешёл на v2'),
        findsOneWidget);

    final failing = FakeSync()..conversationError = 'нет сети';
    await tester.pumpWidget(_wrap(failing, const V2ChatScreen(peer: 'native_web')));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось открыть переписку'), findsOneWidget);
    failing.conversationError = null;
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(find.text('Начните разговор'), findsOneWidget);
  });

  testWidgets('диалог: удаление у себя и отзыв у всех', (tester) async {
    final sync = FakeSync();
    sync.conversations['native_web'] = [
      V2MessageView(
          ref: 'native_web:webdev:in1',
          peer: 'native_web',
          mine: false,
          createdAt: now,
          text: 'входящее',
          status: 'received'),
      V2MessageView(
          ref: 'native_android:primary:out1',
          peer: 'native_web',
          mine: true,
          createdAt: now + 1,
          text: 'исходящее',
          status: 'sent'),
    ];
    await tester.pumpWidget(_wrap(sync, const V2ChatScreen(peer: 'native_web')));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('входящее'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить у себя'));
    await tester.pumpAndSettle();
    expect(sync.deleted, ['native_web:webdev:in1']);
    expect(find.text('входящее'), findsNothing);

    await tester.longPress(find.text('исходящее'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отозвать у всех'));
    await tester.pumpAndSettle();
    expect(sync.retracted, ['native_android:primary:out1']);
    expect(find.text('Сообщение отозвано'), findsOneWidget);
  });

  testWidgets('настройки: копирование кода и сведения об устройствах',
      (tester) async {
    final sync = FakeSync()
      ..profileView = V2ProfileView(
          account: 'native_android',
          rootFingerprint: 'ab' * 32,
          genesisDigest: 'cd' * 32,
          revision: 3,
          leaseExpiresAt: now + 86400000,
          deviceCount: 2,
          sessionId: 'primary');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_wrap(sync, Scaffold(
      body: ListView(children: [V2AccountDetails(profile: sync.profileView!)]),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Код безопасности'), findsOneWidget);
    expect(find.text('cd' * 32), findsNothing);

    String? copied;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.tap(find.text('Код безопасности'));
    await tester.pumpAndSettle();
    expect(find.text('cd' * 32), findsOneWidget);
    await tester.tap(find.text('Скопировать код'));
    await tester.pumpAndSettle();
    expect(copied, 'cd' * 32);
    await tester.tap(find.text('Отпечаток ключа аккаунта'));
    await tester.pumpAndSettle();
    expect(find.text('ab' * 32), findsOneWidget);
    Navigator.of(tester.element(find.text('Скопировать код'))).pop();
    await tester.pumpAndSettle();
    final messengerState = ScaffoldMessenger.of(tester.element(find.byType(V2AccountDetails)));
    messengerState.clearSnackBars();
    messengerState.removeCurrentSnackBar();
    await tester.pumpAndSettle();
    final details = find.text('Сведения об устройствах');
    await tester.scrollUntilVisible(details, 150, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(details), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('Ревизия 3'), findsOneWidget);
    expect(find.text('2 в каталоге'), findsOneWidget);
    sync.emit();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Ревизия 3'), findsOneWidget);
  });

  testWidgets('устройства: ростер, текущее устройство, сверка и error',
      (tester) async {
    final sync = FakeSync()
      ..deviceList = [
        V2DeviceView(
            id: 'primary', fingerprint: 'ef' * 32, current: true, primary: true),
        V2DeviceView(
            id: 'a' * 64, fingerprint: '12' * 32, current: false, primary: false),
      ];
    await tester.pumpWidget(_wrap(sync, const V2DevicesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Основное устройство'), findsOneWidget);
    expect(find.text('Это устройство'), findsOneWidget);
    expect(find.text('Устройство aaaaaaaa…'), findsOneWidget);
    // Навигационные точки в существующие pairing-экраны.
    expect(find.text('Подключить другое устройство'), findsOneWidget);

    await tester.tap(find.byTooltip('Сверить с сервером'));
    await tester.pumpAndSettle();
    expect(sync.devicesRefreshed, true);

    final failing = FakeSync()..devicesError = 'нет сети';
    await tester.pumpWidget(_wrap(failing, const V2DevicesScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось открыть каталог'), findsOneWidget);
    failing.devicesError = null;
    failing.deviceList = sync.deviceList;
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(find.text('Основное устройство'), findsOneWidget);
  });

  test(
      'offline-очередь на реальном store/repository: тот же ciphertext/id, '
      'queued → blocked → sent, без дублей', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final crypto = CryptoService();
    final kp = await RSA.generate(4096);
    final root = await publicSpki(kp.publicKey);
    final folder = await Directory.systemTemp.createTemp('shade-v2-ui-sync-');
    final db = await DatabaseService.openForTest(
        databaseFactoryFfi, '${folder.path}/db');
    final store = V2Store(db);
    final v2 = DeviceV2Crypto(crypto);
    const account = 'ui_native';

    // Легитимный legacy-аккаунт: genesis/manifest подписаны исходным RSA,
    // recovery-ключ независим (полная проверка verifyHistory при seal).
    final backup = await v2.createRecoveryBackup(
        account, root, 'synthetic ui offline recovery phrase');
    final genesis =
        v2.buildLegacyGenesis(account, root, backup['publicKey'] as String);
    genesis['signature'] =
        await crypto.signData(genesisText(genesis), kp.privateKey);
    final manifest = v2.buildLegacyManifest(account, root);
    manifest['signature'] =
        await crypto.signData(manifestText(manifest), kp.privateKey);
    await store.saveAccount(
        account: account,
        root: root,
        genesis: genesis,
        history: [manifest],
        checkpoint: {
          'account': account,
          'rootFingerprint': spkiFingerprint(root),
          'revision': 1,
          'digest': sha256Hex(manifestText(manifest)),
          'genesisDigest': sha256Hex(genesisText(genesis))
        },
        sessionId: 'primary');

    final transport = _ScriptedTransport(crypto);
    final repo = V2ChatRepository(
        transport: transport,
        crypto: crypto,
        store: store,
        account: account,
        root: root,
        privateKey: kp.privateKey);
    await repo.load();
    final sync = V2SyncService(repository: repo, database: db);
    addTearDown(() async {
      sync.dispose();
      transport.dispose();
      await db.close();
      await folder.delete(recursive: true);
    });

    // 1) Offline self-send: конверт запечатан и долговечно закоммичен,
    //    flush не прошёл — сообщение видно как queued.
    transport.mode = 'offline';
    final id = await sync.send(account, 'заметка offline');
    final outbox = await store.outboxAll();
    expect(outbox.length, 1);
    expect(outbox.single['id'], id);
    expect(transport.sent.length, 1);
    var conv = await sync.conversation(account);
    expect(conv.single.text, 'заметка offline');
    expect(conv.single.status, 'queued');

    // 2) Сеть появилась: повтор ТОГО ЖЕ ciphertext/ID, accepted → sent.
    transport.mode = 'accept';
    await sync.syncNow();
    expect(transport.sent.length, 2);
    expect(jsonEncode(transport.sent[0]), jsonEncode(transport.sent[1]),
        reason: 'retry обязан повторять тот же запечатанный конверт');
    expect(await store.outboxAll(), isEmpty);
    conv = await sync.conversation(account);
    expect(conv.length, 1);
    expect(conv.single.status, 'sent');

    // 3) Повторные циклы не плодят дубли и не переотправляют принятое.
    await sync.syncNow();
    await sync.syncNow();
    expect(transport.sent.length, 2);
    expect((await sync.conversation(account)).length, 1);
    expect((await store.messagesByPeer(account)).length, 1);

    // 4) Серверный отказ 409: статус blocked с честной меткой, конверт
    //    остаётся в очереди; после смены условий доставляется тем же ID.
    transport.mode = 'blocked';
    final blockedId = await sync.send(account, 'заблокированное');
    conv = await sync.conversation(account);
    final blockedMessage =
        conv.firstWhere((m) => m.text == 'заблокированное');
    expect(blockedMessage.status, 'blocked');
    expect(blockedMessage.statusLabel, contains('v2'));
    expect(await sync.peerUpgradeBlocked(account), true);
    expect((await store.outboxAll()).single['id'], blockedId);

    transport.mode = 'accept';
    await sync.syncNow();
    conv = await sync.conversation(account);
    expect(conv.length, 2);
    expect(conv.every((m) => m.status == 'sent'), true);
    expect(transport.sent.last['id'], blockedId);
    expect(await store.outboxAll(), isEmpty);
    expect((await store.messagesByPeer(account)).length, 2);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test(
      'offline peer-seal через contactHistory: запечатка без сети, '
      'расшифровка собеседником, retry тем же конвертом, fail-closed',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final crypto = CryptoService();
    final v2 = DeviceV2Crypto(crypto);
    final folder = await Directory.systemTemp.createTemp('shade-v2-ui-peer-');
    final db = await DatabaseService.openForTest(
        databaseFactoryFfi, '${folder.path}/db');
    final store = V2Store(db);

    final own = await _buildIdentity(crypto, v2, 'ui_native');
    await store.saveAccount(
        account: 'ui_native',
        root: own.root,
        genesis: own.genesis,
        history: [own.manifest],
        checkpoint: own.checkpoint,
        sessionId: 'primary');
    final peer = await _buildIdentity(crypto, v2, 'ui_peer');
    final peerDigest = sha256Hex(genesisText(peer.genesis));

    final transport = _ScriptedTransport(crypto);
    final repo = V2ChatRepository(
        transport: transport,
        crypto: crypto,
        store: store,
        account: 'ui_native',
        root: own.root,
        privateKey: own.privateKey);
    await repo.load();
    final sync = V2SyncService(repository: repo, database: db);
    addTearDown(() async {
      sync.dispose();
      transport.dispose();
      await db.close();
      await folder.delete(recursive: true);
    });

    // 0) ОНЛАЙН-верификация контакта: confirmContact сверяет genesis digest
    //    и цепочку, долговечно сохраняет проверенную history (schema v12).
    transport.mode = 'accept';
    transport.directoryResult = {
      'root': peer.root,
      'genesis': peer.genesis,
      'history': [peer.manifest]
    };
    await sync.confirmContact('ui_peer', peerDigest);
    final verifiedContact = await store.loadContact('ui_peer');
    expect(verifiedContact!['confirmed'], true);
    expect(verifiedContact['history'], isNotNull);

    // 1) Сеть выключена: peer-send запечатывается из сохранённой history и
    //    долговечно коммитится; сетевых попыток не было.
    transport.mode = 'offline';
    transport.directoryResult = null;
    final id = await sync.send('ui_peer', 'peer offline заметка');
    expect(transport.sent, isEmpty);
    final outbox = await store.outboxAll();
    expect(outbox.single['id'], id);
    var conv = await sync.conversation('ui_peer');
    expect(conv.single.text, 'peer offline заметка');
    expect(conv.single.status, 'queued');

    // 2) Собеседник расшифровывает конверт своим ключом (fanout корректен).
    final sealed = outbox.single['message'] as Map<String, dynamic>;
    final plain = await v2.openMessage(
        {
          'message': sealed,
          'senderHistory': [own.manifest],
          'recipientHistory': [peer.manifest]
        },
        DeviceV2Session(
            account: 'ui_peer',
            id: 'primary',
            encryptionKey: peer.root,
            signingKey: peer.root,
            encryptionPrivateKey: peer.privateKey,
            signingPrivateKey: peer.privateKey),
        AccountTrust(root: own.root, genesis: own.genesis),
        AccountTrust(root: peer.root, genesis: peer.genesis));
    expect(plain, 'peer offline заметка');

    // 3) Сеть вернулась: retry ТОГО ЖЕ конверта, accepted → sent; затем
    //    подписанная status-проекция собеседника даёт delivered. Без дублей.
    transport.mode = 'accept';
    await sync.syncNow();
    expect(transport.sent.single['id'], id);
    expect(await store.outboxAll(), isEmpty);
    conv = await sync.conversation('ui_peer');
    expect(conv.single.status, 'sent');
    transport.statusResult = {
      'ui_native:primary:$id': [
        {'id': 'primary', 'acknowledgedAt': DateTime.now().millisecondsSinceEpoch}
      ]
    };
    await sync.syncNow();
    conv = await sync.conversation('ui_peer');
    expect(conv.single.status, 'delivered');
    await sync.syncNow();
    expect(transport.sent.length, 1);
    expect((await store.messagesByPeer('ui_peer')).length, 1);

    // 4) Fail-closed: подтверждённый контакт БЕЗ history (старая запись) —
    //    честный отказ до первой онлайн-верификации, очередь пуста.
    await store.saveContact(
        account: 'old_peer',
        root: peer.root,
        genesis: peer.genesis,
        checkpoint: peer.checkpoint,
        genesisDigest: peerDigest,
        confirmed: true);
    await expectLater(
        sync.send('old_peer', 'не должно уйти'), throwsA(isA<StateError>()));
    expect(await store.outboxAll(), isEmpty);

    // 5) Fail-closed: history не сходится с checkpoint (подмена/rollback) —
    //    verifyHistory блокирует запечатку ДО коммита.
    await store.saveContact(
        account: 'evil_peer',
        root: peer.root,
        genesis: peer.genesis,
        checkpoint: {...peer.checkpoint, 'digest': 'ff' * 32},
        genesisDigest: peerDigest,
        confirmed: true,
        history: [peer.manifest]);
    await expectLater(sync.send('evil_peer', 'подмена'),
        throwsA(predicate((Object e) => '$e'.contains('fork'))));
    expect(await store.outboxAll(), isEmpty);
    expect(transport.sent.length, 1);
  }, timeout: const Timeout(Duration(minutes: 4)));
}

/// Легитимная legacy-идентичность для тестов: genesis/manifest подписаны
/// исходным RSA, recovery-ключ независим (полная проверка verifyHistory).
class _Identity {
  final String root;
  final String privateKey;
  final Map<String, dynamic> genesis;
  final Map<String, dynamic> manifest;
  final Map<String, dynamic> checkpoint;

  const _Identity({
    required this.root,
    required this.privateKey,
    required this.genesis,
    required this.manifest,
    required this.checkpoint,
  });
}

Future<_Identity> _buildIdentity(
    CryptoService crypto, DeviceV2Crypto v2, String account) async {
  final kp = await RSA.generate(4096);
  final root = await publicSpki(kp.publicKey);
  final backup = await v2.createRecoveryBackup(
      account, root, 'synthetic ui offline recovery phrase');
  final genesis =
      v2.buildLegacyGenesis(account, root, backup['publicKey'] as String);
  genesis['signature'] =
      await crypto.signData(genesisText(genesis), kp.privateKey);
  final manifest = v2.buildLegacyManifest(account, root);
  manifest['signature'] =
      await crypto.signData(manifestText(manifest), kp.privateKey);
  return _Identity(
      root: root,
      privateKey: kp.privateKey,
      genesis: genesis,
      manifest: manifest,
      checkpoint: {
        'account': account,
        'rootFingerprint': spkiFingerprint(root),
        'revision': 1,
        'digest': sha256Hex(manifestText(manifest)),
        'genesisDigest': sha256Hex(genesisText(genesis))
      });
}
