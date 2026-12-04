/// Оркестрация синхронизации device-v2 для native UI.
///
/// Слой поверх готового стека repository/store/transport: полный цикл sync
/// (lease → outbox → inbox → legacy-мост → tombstones → статусы доставки),
/// wake-hints и периодический опрос, проекции для экранов (список чатов,
/// диалог, профиль, устройства) и долговечная offline-очередь исходящих.
///
/// Queue-контракт как в web (client/web/alpha-client.mjs): сообщение сначала
/// коммитится в подписанный outbox (V2Store), retry повторяет ТОТ ЖЕ
/// ciphertext/ID и никогда не перешифровывает сообщение после неоднозначной
/// отправки. Статусы: queued (в очереди), blocked (сервер отклонил: 400/409),
/// accepted → sent/delivered/read по подписанной status-проекции.
///
/// Offline: уже запечатанные сообщения переживают любой сбой сети и
/// доставляются повторным flush; self-chat запечатывается полностью offline
/// (свой каталог хранится в store). Новый peer-send без сети запечатывается
/// против последней ОНЛАЙН-проверенной history контакта (contactHistory):
/// fail-closed — без подтверждённого контакта или проверенной цепочки
/// честный отказ, подмена/rollback истории блокируется verifyHistory.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../database/database_service.dart';
import 'crypto.dart';
import 'payload.dart';
import 'protocol.dart';
import 'repository.dart';
import 'store.dart';
import 'transport.dart';

/// Сообщение диалога, готовое к отрисовке (статусы веб-контракта).
class V2MessageView {
  final String ref;
  final String peer;
  final bool mine;
  final int createdAt;
  final String text;
  final Map<String, dynamic>? reply;
  final bool isImage;
  final Uint8List? imageData;
  final bool mediaPending;
  final String? mediaMime;
  final String? mediaId;
  final String? myReaction;
  final String? peerReaction;
  bool get isVoice => isVoiceMime(mediaMime);
  String get reactionRef => mediaId == null ? ref : 'media:$mediaId';
  String get preview => isVoice
      ? 'Голосовое сообщение'
      : isImage || mediaPending
          ? 'Фото'
          : text;
  final List<String> chunkRefs;
  Iterable<String> get refs => chunkRefs.isEmpty ? [ref] : chunkRefs;

  /// queued | blocked | sent | delivered | read | received | retracted.
  final String status;
  final String? statusLabel;

  const V2MessageView({
    required this.ref,
    required this.peer,
    required this.mine,
    required this.createdAt,
    required this.text,
    this.reply,
    this.isImage = false,
    this.imageData,
    this.mediaPending = false,
    this.mediaMime,
    this.mediaId,
    this.myReaction,
    this.peerReaction,
    this.chunkRefs = const [],
    required this.status,
    this.statusLabel,
  });
}

/// Строка списка чатов: последнее сообщение + его статус.
class V2ChatSummary {
  final String peer;
  final bool confirmed;
  final int? lastAt;
  final String? lastText;
  final bool lastMine;
  final bool lastIsImage;
  final String? lastMediaMime, thumbnailRef;
  final Future<Uint8List?> Function()? loadThumbnail;
  final String? lastStatus;
  final int pendingCount;
  final int unread;

  const V2ChatSummary({
    required this.peer,
    required this.confirmed,
    this.lastAt,
    this.lastText,
    this.lastMine = false,
    this.lastIsImage = false,
    this.lastMediaMime,
    this.thumbnailRef,
    this.loadThumbnail,
    this.lastStatus,
    this.pendingCount = 0,
    this.unread = 0,
  });
}

/// Устройство из проверенного каталога аккаунта.
class V2DeviceView {
  final String id;
  final String fingerprint;
  final bool current;
  final bool primary;

  const V2DeviceView({
    required this.id,
    required this.fingerprint,
    required this.current,
    required this.primary,
  });
}

/// Профиль устройства v2: имя, якорь, каталог. displayName/avatar через
/// profile API в native-транспорте пока нет — экран показывает имя+ключ.
class V2ProfileView {
  final String account;
  final String rootFingerprint;
  final String genesisDigest;
  final int revision;
  final int leaseExpiresAt;
  final int deviceCount;
  final String sessionId;

  const V2ProfileView({
    required this.account,
    required this.rootFingerprint,
    required this.genesisDigest,
    required this.revision,
    required this.leaseExpiresAt,
    required this.deviceCount,
    required this.sessionId,
  });
}

class V2TypingEvent {
  final String account;
  final int until;
  const V2TypingEvent(this.account, this.until);
}

class V2PresenceEvent {
  final String account;
  final bool online;
  const V2PresenceEvent(this.account, this.online);
}

/// UI-контракт синхронизации. Реализация — поверх V2ChatRepository;
/// widget-тесты подменяют провайдер fake-реализацией этого интерфейса.
abstract class V2SyncService {
  factory V2SyncService({
    required V2ChatRepository repository,
    required DatabaseService database,
  }) =>
      _V2SyncService(repository);

  String get account;
  bool get syncing;
  String? get lastError;

  /// Инвалидация проекций: после sync-цикла, отправки, удаления, отзыва.
  Stream<void> get changes;
  Stream<V2TypingEvent> get typing;
  Stream<V2PresenceEvent> get presence;

  /// Wake-hints + периодический опрос + socket (потерянные hints чинятся
  /// подписанным fetch). Вызывается один раз после enrollment/restore.
  void start();
  Future<void> syncNow();

  Future<List<V2ChatSummary>> chats();
  Future<List<V2MessageView>> conversation(String peer);

  /// Отправка с долговечной очередью: сетевой сбой не теряет сообщение.
  Future<String> send(String peer, String text, {Map<String, dynamic>? reply});
  Future<void> sendImage(String peer, List<int> bytes,
      {String mime = 'image/jpeg'});
  Future<void> confirmContact(String peer, String? genesisDigest);
  Future<bool> peerUpgradeBlocked(String peer);
  Future<void> markRead(List<String> refs);
  Future<void> deleteLocal(String ref);
  Future<void> retract(String ref);

  void watch(String peer);
  void unwatch(String peer);
  void sendTyping(String peer);

  Future<V2ProfileView?> profile();
  Future<List<V2DeviceView>> devices({bool refresh = false});

  void dispose();
}

/// Коды серверных отказов (400/409), при которых повтор ТОГО ЖЕ конверта
/// бессмысленен до изменения условий: собеседник не на v2 либо каталог/
/// сообщение детерминированно отклонены. Остальные ошибки — retryable.
bool _isBlockedCode(String? code) =>
    code == 'peer_upgrade_required' || code == 'operation_rejected';

String _blockedLabel(String? code) => code == 'peer_upgrade_required'
    ? 'Собеседник ещё не перешёл на v2 — сообщение будет доставлено после перехода'
    : 'Сервер отклонил сообщение (устаревший каталог или конфликт)';

bool _isNetworkError(Object error) =>
    error is SocketException || error is HttpException;

String _errorText(Object error) {
  if (error is AlphaTransportException) {
    return switch (error.code) {
      'login_required' => 'Сессия истекла — подключите устройство заново',
      'peer_upgrade_required' => 'Собеседник ещё не перешёл на v2',
      'rate_limited' => 'Слишком много запросов — повторим позже',
      'device_queue_full' => 'Очередь доставки заполнена — повторим позже',
      'operation_rejected' => 'Сервер отклонил операцию',
      _ => 'Сервер недоступен (${error.code})',
    };
  }
  if (_isNetworkError(error)) return 'Нет соединения с сервером';
  if (error is ProtocolException) return error.reason;
  if (error is StateError) return error.message;
  return 'Ошибка синхронизации';
}

class _V2SyncService with WidgetsBindingObserver implements V2SyncService {
  final V2ChatRepository _repository;

  final _changes = StreamController<void>.broadcast();
  final _typing = StreamController<V2TypingEvent>.broadcast();
  final _presence = StreamController<V2PresenceEvent>.broadcast();

  Timer? _wakeDebounce;
  bool _started = false;
  bool _backgrounded = false;
  bool _syncing = false;
  bool _pendingWake = false;
  bool _disposed = false;
  String? _lastError;
  int _retractionCursor = 0;
  final _previews = <String,
      ({String ref, String key, String payload, String text, String? mime,
        String? mediaId, int? parts})>{};

  /// Сериализация отправок: before/after-снимок outbox однозначно определяет,
  /// успел ли repository закоммитить конверт до сетевого сбоя.
  Future<void> _sendQueue = Future.value();

  _V2SyncService(this._repository);

  V2Store get _store => _repository.store;
  AlphaTransport get _transport => _repository.transport;

  /// Текущая сессия устройства (primary-якорь либо вторичное устройство из
  /// completePairing/recoverWithBackup): id и ключи для auth/расшифровки.
  DeviceV2Session get _session => _repository.session;
  String get _sessionId => _session.id;

  @override
  String get account => _repository.account;
  @override
  bool get syncing => _syncing;
  @override
  String? get lastError => _lastError;
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<V2TypingEvent> get typing => _typing.stream;
  @override
  Stream<V2PresenceEvent> get presence => _presence.stream;

  void _emit() {
    if (!_disposed && !_changes.isClosed) _changes.add(null);
  }

  @override
  void start() {
    if (_started || _disposed) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _transport.onWake = _scheduleSync;
    _transport.onTyping = (account, until) {
      if (!_typing.isClosed) _typing.add(V2TypingEvent(account, until));
    };
    _transport.onPresence = (account, online) {
      if (!_presence.isClosed) _presence.add(V2PresenceEvent(account, online));
    };
    _transport.startPolling();
    unawaited(_transport.connectSocket(
        account: account,
        id: _sessionId,
        privateKey: _session.signingPrivateKey));
    unawaited(syncNow());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      _transport.resumeSocket();
      _scheduleSync();
    }
  }

  void _scheduleSync() {
    if (_disposed) return;
    if (_syncing) {
      _pendingWake = true;
      return;
    }
    _wakeDebounce?.cancel();
    _wakeDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!_disposed) unawaited(syncNow());
    });
  }

  @override
  Future<void> syncNow() async {
    if (_syncing || _disposed || !_repository.enrolled) return;
    _syncing = true;
    _emit();
    Object? firstError;
    // Каждый шаг независим: сбой outbox не блокирует разбор входящих
    // (как в web-контракте), ошибка цикла видна UI, но не роняет его.
    Future<void> step(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        firstError ??= error;
      }
    }

    await step(() => _repository.renewLease());
    final inboxFirst = _repository.hasOutboxBackoff;
    if (!inboxFirst) await step(() => _repository.flushOutbox());
    await step(() async {
      await _repository.syncInbox();
    });
    if (inboxFirst) await step(() => _repository.flushOutbox());
    await step(() async {
      await _repository.syncLegacyInbox();
    });
    await step(() async {
      _retractionCursor =
          await _repository.syncRetractions(since: _retractionCursor);
    });
    await step(() async {
      final refs = await _recentOutRefs();
      if (refs.isNotEmpty) await _repository.refreshDelivery(refs);
    });

    _lastError = firstError == null ? null : _errorText(firstError!);
    _syncing = false;
    _emit();
    if (_pendingWake) {
      _pendingWake = false;
      _scheduleSync();
    }
  }

  Future<List<String>> _recentOutRefs() async {
    final db = await _store.chatDatabase;
    final rows =
        await db.rawQuery("SELECT ref FROM v2_messages WHERE direction='out' "
            'ORDER BY created_at DESC LIMIT 200');
    return [for (final row in rows) row['ref'] as String];
  }

  /// Расшифровка собственного конверта запечатанного outbox-сообщения:
  /// конверт адресован текущему устройству и шифровался его публичным ключом.
  Future<Map<String, dynamic>> _decodeOutboxMessage(
      Map<String, dynamic> message) async {
    final own = (message['envelopes'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere(
            (e) => e['account'] == account && e['deviceId'] == _sessionId);
    final plain = await _repository.crypto
        .decryptData(jsonEncode(own['payload']), _session.encryptionPrivateKey);
    return decodePayload(plain);
  }

  /// Ключ расшифровки строки истории: bridged v1 — исходный RSA;
  /// v2 — ключ ТЕКУЩЕГО устройства (у primary совпадает с якорем).
  String _rowKey(String ref) => ref.startsWith('v1:')
      ? (_repository.legacyPrivateKey ?? _repository.privateKey)
      : _session.encryptionPrivateKey;

  Future<String> _deliveryStatus(String ref) async {
    final devices = await _store.deliveryFor(ref);
    if (devices.any((d) => d['readAt'] != null)) return 'read';
    if (devices.any((d) => d['acknowledgedAt'] != null)) return 'delivered';
    return 'sent';
  }

  Future<({String text, String? mime, String? mediaId, int? parts})> _messagePreview(
      String peer, Map<String, Object?> row) async {
    final ref = row['ref'] as String;
    final key = _rowKey(ref);
    final payload = row['payload'] as String;
    final cached = _previews[peer];
    if (cached != null &&
        cached.ref == ref &&
        cached.key == key &&
        cached.payload == payload) {
      return (text: cached.text, mime: cached.mime,
          mediaId: cached.mediaId, parts: cached.parts);
    }
    final plain = await _repository.crypto.decryptData(payload, key);
    final decoded = decodePayload(plain);
    final media = decoded['media'] as Map?;
    final mime = media?['mime'] as String?;
    final legacyPhoto = ref.startsWith('v1:') && plain.startsWith('IMG:');
    final text = legacyPhoto || mime?.startsWith('image/') == true
        ? 'Фото'
        : _mediaLabel(mime) ?? decoded['text'] as String? ?? '';
    final preview = (text: text, mime: legacyPhoto ? 'image/legacy' : mime,
        mediaId: media?['id'] as String?, parts: media?['total'] as int?);
    if (!_disposed) {
      if (_previews.length >= 256 && !_previews.containsKey(peer)) {
        _previews.remove(_previews.keys.first);
      }
      _previews[peer] = (ref: ref, key: key, payload: payload, text: preview.text,
          mime: preview.mime, mediaId: preview.mediaId, parts: preview.parts);
    }
    return preview;
  }

  static String? _mediaLabel(String? mime) => switch (mime?.split('/').first) {
    'image' => 'Фото',
    'audio' => 'Голосовое сообщение',
    'video' => 'Видео',
    _ => null,
  };

  // Preview only a recent attachment while its list row is visible. Use the
  // same local decryption and assembly as the conversation, with bounded reads.
  Future<Uint8List?> _chatPhoto(String peer, Map<String, Object?> row,
      String? mediaId, int? total) async {
    if (_disposed) return null;
    final db = await _store.chatDatabase;
    final current = await db.rawQuery('''
      SELECT payload, status FROM v2_messages WHERE peer = ? AND ref = ?
    ''', [peer, row['ref']]);
    if (_disposed || current.isEmpty || current.first['status'] == 'retracted') {
      return null;
    }
    final ref = row['ref'] as String;
    if (mediaId == null) {
      final text = await _repository.crypto.decryptData(
          current.first['payload'] as String, _rowKey(ref));
      return text.startsWith('IMG:') ? base64Decode(text.substring(4)) : null;
    }
    if (total == null || total < 1 || total > 64) return null;
    final recent = await db.rawQuery('''
      SELECT ref, payload, status FROM v2_messages
      WHERE peer = ? AND direction = ? AND created_at <= ?
      ORDER BY created_at DESC, ref DESC LIMIT ?
    ''', [peer, row['direction'], row['created_at'], total + 12]);
    final parts = <int, Map<String, dynamic>>{};
    for (final entry in recent) {
      if (_disposed) return null;
      final plain = await _repository.crypto.decryptData(
          entry['payload'] as String, _rowKey(entry['ref'] as String));
      final media = decodePayload(plain)['media'] as Map<String, dynamic>?;
      if (media == null || media['id'] != mediaId) continue;
      if (entry['status'] == 'retracted') return null;
      parts.putIfAbsent(media['index'] as int, () => media);
    }
    return assembleMedia(parts.values.toList());
  }

  @override
  Future<List<V2ChatSummary>> chats() async {
    final contacts = <String, bool>{
      for (final c in await _store.listContacts())
        c['account'] as String: c['confirmed'] == true
    };
    final db = await _store.chatDatabase;
    final rows = await db.rawQuery('''
      SELECT m.peer, m.ref, m.created_at, m.direction, m.payload, m.status,
        CASE
          WHEN m.direction != 'out' THEN 'received'
          WHEN EXISTS (SELECT 1 FROM v2_delivery d WHERE d.ref = m.ref AND d.read_at IS NOT NULL) THEN 'read'
          WHEN EXISTS (SELECT 1 FROM v2_delivery d WHERE d.ref = m.ref AND d.acknowledged_at IS NOT NULL) THEN 'delivered'
          ELSE 'sent'
        END AS delivery_status
      FROM (SELECT DISTINCT peer FROM v2_messages) AS peers
      JOIN v2_messages AS m ON m.ref = (
        SELECT ref FROM v2_messages WHERE peer = peers.peer AND status != 'reaction'
        ORDER BY created_at DESC, ref DESC LIMIT 1
      )
    ''');
    final latest = {for (final row in rows) row['peer'] as String: row};
    final pendingByPeer = <String, List<Map<String, dynamic>>>{};
    for (final entry in await _store.outboxAll()) {
      (pendingByPeer[entry['peer'] as String] ??= []).add(entry);
    }
    final peers = <String>{
      account, // «Избранное» доступно всегда, без подтверждения контакта
      ...contacts.keys,
      ...latest.keys,
      ...pendingByPeer.keys,
    };

    final unread = await _store.unreadCounts();
    final summaries = <V2ChatSummary>[];
    for (final peer in peers) {
      final pending = pendingByPeer[peer] ?? const [];
      int? lastAt;
      String? lastText;
      var lastMine = false;
      var lastIsImage = false;
      String? lastMediaMime, thumbnailRef;
      Future<Uint8List?> Function()? loadThumbnail;
      String? lastStatus;

      for (final entry in pending.reversed) {
        final message = entry['message'] as Map<String, dynamic>;
        final decoded = await _decodeOutboxMessage(message);
        if (decoded['reaction'] != null) continue;
        lastAt = message['createdAt'] as int;
        lastMine = true;
        final media = decoded['media'] as Map?;
        lastMediaMime = media?['mime'] as String?;
        lastIsImage = lastMediaMime?.startsWith('image/') == true;
        lastText = _mediaLabel(lastMediaMime) ?? decoded['text'] as String? ?? '';
        lastStatus = _isBlockedCode(entry['lastError'] as String?)
            ? 'blocked'
            : 'queued';
        break;
      }
      if (lastAt == null) {
        final row = latest[peer];
        if (row != null) {
          lastAt = row['created_at'] as int;
          lastMine = row['direction'] == 'out';
          if (row['status'] == 'retracted') {
            _previews.remove(peer);
            lastStatus = 'retracted';
            lastText = 'Сообщение отозвано';
          } else {
            final preview = await _messagePreview(peer, row);
            lastMediaMime = preview.mime;
            lastIsImage = preview.mime?.startsWith('image/') == true;
            if (lastIsImage) {
              thumbnailRef = '${row['ref']}:$_retractionCursor';
              loadThumbnail = () => _chatPhoto(peer, row, preview.mediaId, preview.parts);
            }
            lastText = preview.text;
            lastStatus = row['delivery_status'] as String;
          }
        }
      }

      summaries.add(V2ChatSummary(
        peer: peer,
        confirmed: peer == account || contacts[peer] == true,
        lastAt: lastAt,
        lastText: lastText,
        lastMine: lastMine,
        lastIsImage: lastIsImage,
        lastMediaMime: lastMediaMime,
        thumbnailRef: thumbnailRef,
        loadThumbnail: loadThumbnail,
        lastStatus: lastStatus,
        pendingCount: pending.length,
        unread: unread[peer] ?? 0,
      ));
    }

    summaries.sort((a, b) {
      if (a.peer == account) return -1;
      if (b.peer == account) return 1;
      final at = (b.lastAt ?? 0).compareTo(a.lastAt ?? 0);
      return at != 0 ? at : a.peer.compareTo(b.peer);
    });
    return summaries;
  }

  @override
  Future<List<V2MessageView>> conversation(String peer) async {
    final rows = await _repository.getMessages(peer);
    final entries = <({
      Map<String, dynamic> entry,
      Map<String, dynamic> message,
      Map<String, dynamic> decoded
    })>[];
    for (final entry in await _store.outboxAll()) {
      if (entry['peer'] != peer) continue;
      final message = entry['message'] as Map<String, dynamic>;
      entries.add((
        entry: entry,
        message: message,
        decoded: await _decodeOutboxMessage(message)
      ));
    }
    final events =
        <({String target, String? emoji, bool mine, int time, String ref})>[
      for (final row in rows)
        if (row['reaction'] is Map && row['status'] != 'retracted')
          (
            target: row['reaction']['target'] as String,
            emoji: row['reaction']['emoji'] as String?,
            mine: row['direction'] == 'out',
            time: row['createdAt'] as int,
            ref: row['ref'] as String
          ),
      for (final item in entries)
        if (item.decoded['reaction'] is Map &&
            !_isBlockedCode(item.entry['lastError'] as String?))
          (
            target: item.decoded['reaction']['target'] as String,
            emoji: item.decoded['reaction']['emoji'] as String?,
            mine: true,
            time: item.message['createdAt'] as int,
            ref: messageRef(item.message)
          ),
    ]..sort((a, b) {
            final time = a.time.compareTo(b.time);
            return time != 0 ? time : a.ref.compareTo(b.ref);
          });
    final ownReactions = <String, String?>{};
    final peerReactions = <String, String?>{};
    for (final event in events) {
      (event.mine ? ownReactions : peerReactions)[event.target] = event.emoji;
    }
    final views = <V2MessageView>[];
    for (final row in rows) {
      if (row['reaction'] != null) continue;
      final mine = row['direction'] == 'out';
      final ref = row['ref'] as String;
      final String status;
      if (row['status'] == 'retracted') {
        status = 'retracted';
      } else if (mine) {
        status = await _deliveryStatus(ref);
      } else {
        status = 'received';
      }
      final mediaId = row['mediaId'] as String?;
      final target = mediaId == null ? ref : 'media:$mediaId';
      views.add(V2MessageView(
        ref: ref,
        peer: peer,
        mine: mine,
        createdAt: row['createdAt'] as int,
        text: row['text'] as String? ?? '',
        reply: row['reply'] as Map<String, dynamic>?,
        isImage: row['isImage'] == true,
        imageData: row['imageData'] as Uint8List?,
        mediaPending: row['mediaPending'] == true,
        mediaId: mediaId,
        mediaMime: row['mediaMime'] as String?,
        myReaction: ownReactions[target],
        peerReaction: peerReactions[target],
        chunkRefs: (row['chunkRefs'] as List?)?.cast<String>() ?? const [],
        status: status,
      ));
    }

    // Долговечная очередь: запечатанные, но ещё не принятые сервером.
    final mediaParts = <String, List<Map<String, dynamic>>>{};
    final mediaStatus = <String, String>{};
    for (final (:entry, :message, :decoded) in entries) {
      if (decoded['reaction'] != null) continue;
      final status =
          _isBlockedCode(entry['lastError'] as String?) ? 'blocked' : 'queued';
      final media = decoded['media'];
      if (media is Map<String, dynamic>) {
        final id = media['id'] as String;
        (mediaParts[id] ??= []).add({
          ...decoded,
          'ref': messageRef(message),
          'createdAt': message['createdAt']
        });
        // Агрегация статуса медиа: blocked любого чанка блокирует запись.
        if (status == 'blocked' || mediaStatus[id] != 'blocked') {
          mediaStatus[id] = status;
        }
        continue;
      }
      views.add(V2MessageView(
        ref: messageRef(message),
        peer: peer,
        mine: true,
        createdAt: message['createdAt'] as int,
        myReaction: ownReactions[messageRef(message)],
        peerReaction: peerReactions[messageRef(message)],
        text: decoded['text'] as String? ?? '',
        reply: decoded['reply'] as Map<String, dynamic>?,
        status: status,
        statusLabel: status == 'blocked'
            ? _blockedLabel(entry['lastError'] as String?)
            : null,
      ));
    }
    for (final entry in mediaParts.entries) {
      final parts = entry.value;
      final assembled = assembleMedia(
          parts.map((p) => p['media'] as Map<String, dynamic>).toList());
      final first = parts.first;
      views.add(V2MessageView(
        ref: first['ref'] as String,
        peer: peer,
        mine: true,
        createdAt: first['createdAt'] as int,
        text: '',
        isImage: !isVoiceMime(first['media']['mime']),
        imageData: assembled,
        mediaId: entry.key,
        mediaMime: first['media']['mime'] as String,
        myReaction: ownReactions['media:${entry.key}'],
        peerReaction: peerReactions['media:${entry.key}'],
        mediaPending: assembled == null,
        chunkRefs: [for (final p in parts) p['ref'] as String],
        status: mediaStatus[entry.key] ?? 'queued',
      ));
    }

    views.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return views;
  }

  @override
  Future<String> send(String peer, String text, {Map<String, dynamic>? reply}) {
    final result = _sendQueue.then((_) => _send(peer, text, reply: reply));
    _sendQueue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<String> _send(String peer, String text,
      {Map<String, dynamic>? reply}) async {
    final before =
        (await _store.outboxAll()).map((e) => e['id'] as String).toSet();
    try {
      final id = await _repository.sendMessage(peer, text, reply: reply);
      _emit();
      return id;
    } catch (error) {
      if (_isNetworkError(error) ||
          error is AlphaTransportException && error.status == 429) {
        // repository коммитит конверт в outbox ДО flush: сетевой сбой
        // доставки не отменяет отправку — сообщение остаётся в очереди
        // тем же ciphertext/ID и будет доставлено повторным sync.
        final after = await _store.outboxAll();
        final added =
            after.where((e) => e['peer'] == peer && !before.contains(e['id']));
        if (added.isNotEmpty) {
          _emit();
          return added.last['id'] as String;
        }
        // Конверт не был закоммичен (сбой сети до seal): offline-seal
        // против pinned каталога контакта.
        return _sealOfflinePeer(peer, encodePayload(text, reply));
      }
      rethrow;
    }
  }

  /// Offline-seal peer-чата против закреплённого каталога: history контакта
  /// сохраняется долговечно при каждой успешной ОНЛАЙН-верификации
  /// (confirmContact/_peerDirectory). Lease и цепочки сверяются внутри
  /// sealMessage (verifyHistory против checkpoint): подмена/rollback/fork
  /// блокируют запечатку ДО коммита. Конверт коммитится в outbox тем же
  /// ciphertext/ID — retry через flushOutbox, без перешифрования.
  Future<String> _sealOfflinePeer(String peer, String payload) async {
    final acc = _repository.accountSnapshot;
    final ownHistory = _repository.ownHistory;
    if (acc == null || ownHistory == null) {
      throw StateError('Устройство не зарегистрировано в device-v2.');
    }
    final self = peer == account;
    final contact = self ? null : await _store.loadContact(peer);
    if (!self && (contact == null || contact['confirmed'] != true)) {
      throw StateError('Контакт не подтверждён: сверьте genesis digest.');
    }
    final peerHistory =
        self ? ownHistory : await _repository.contactHistory(peer);
    if (peerHistory == null) {
      throw StateError(
          'Нет соединения: каталог собеседника ещё не проверен онлайн. Повторите отправку после подключения.');
    }
    final message = await _repository.v2.sealMessage(
        payload,
        ownHistory,
        peerHistory,
        // Текущая сессия устройства: flushOutbox ищет свой конверт по тому
        // же deviceId, retry подписывается тем же ключом сессии.
        _session,
        AccountTrust(
            root: _repository.root,
            genesis: acc['genesis'] as Map<String, dynamic>,
            checkpoint: acc['checkpoint'] as Map<String, dynamic>),
        AccountTrust(
            root: self ? _repository.root : contact!['root'] as String,
            genesis: self
                ? acc['genesis'] as Map<String, dynamic>
                : contact!['genesis'] as Map<String, dynamic>,
            checkpoint: self
                ? acc['checkpoint'] as Map<String, dynamic>
                : contact!['checkpoint'] as Map<String, dynamic>));
    await _store.putOutbox(message['id'] as String, peer, message);
    _emit();
    return message['id'] as String;
  }

  @override
  Future<void> sendImage(String peer, List<int> bytes,
      {String mime = 'image/jpeg'}) {
    final result = _sendQueue.then((_) async {
      if (isVoiceMime(mime) && (bytes.length < 128 || bytes.length > 2097152)) {
        throw StateError('Некорректный размер голосового сообщения');
      }
      await _repository.queueMedia(peer, Uint8List.fromList(bytes), mime: mime);
      _emit();
      _scheduleSync();
    });
    _sendQueue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<void> confirmContact(String peer, String? genesisDigest) async {
    await _repository.confirmContact(peer, genesisDigest);
    _emit();
  }

  @override
  Future<bool> peerUpgradeBlocked(String peer) =>
      _repository.isPeerUpgradeBlocked(peer);

  @override
  Future<void> markRead(List<String> refs) async {
    if (refs.isEmpty) return;
    for (var i = 0; i < refs.length; i += 100) {
      final batch = refs.skip(i).take(100).toList();
      await _store.rememberRead(batch);
      await _repository.markRead(batch);
    }
  }

  @override
  Future<void> deleteLocal(String ref) async {
    await _repository.deleteLocal(ref);
    _emit();
  }

  @override
  Future<void> retract(String ref) async {
    await _repository.retractMessage(ref);
    _emit();
  }

  @override
  void watch(String peer) => _transport.watch(peer);
  @override
  void unwatch(String peer) => _transport.unwatch(peer);
  @override
  void sendTyping(String peer) => _transport.sendTyping(peer);

  @override
  Future<V2ProfileView?> profile() async {
    final acc = _repository.accountSnapshot;
    if (acc == null) return null;
    final history = acc['history'] as List;
    final tip = history.last as Map<String, dynamic>;
    return V2ProfileView(
      account: account,
      rootFingerprint: spkiFingerprint(_repository.root),
      genesisDigest:
          sha256Hex(genesisText(acc['genesis'] as Map<String, dynamic>)),
      revision: tip['revision'] as int,
      leaseExpiresAt: tip['expiresAt'] as int,
      deviceCount: (tip['devices'] as List).length,
      sessionId: acc['sessionId'] as String? ?? 'primary',
    );
  }

  @override
  Future<List<V2DeviceView>> devices({bool refresh = false}) async {
    final acc = _repository.accountSnapshot;
    if (acc == null) return [];
    var tip = (acc['history'] as List).last as Map<String, dynamic>;
    if (refresh) {
      // Read-only сверка с сервером: цепочка проверяется от genesis против
      // закреплённого checkpoint; локальное состояние не перезаписывается.
      // Auth — текущим устройством.
      final dir = await _transport.directory(account,
          account: account,
          id: _sessionId,
          privateKey: _session.signingPrivateKey);
      await _repository.v2.verifier.verifyHistory(dir['history'] as List,
          dir['root'] as String, acc['checkpoint'] as Map<String, dynamic>,
          genesis: dir['genesis'] as Map<String, dynamic>);
      tip = (dir['history'] as List).last as Map<String, dynamic>;
    }
    return [
      for (final d in (tip['devices'] as List).cast<Map<String, dynamic>>())
        V2DeviceView(
          id: d['id'] as String,
          fingerprint: spkiFingerprint(d['encryptionKey'] as String),
          current: d['id'] == _sessionId,
          primary: d['id'] == 'primary',
        )
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    _previews.clear();
    _wakeDebounce?.cancel();
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _transport.onWake = null;
      _transport.onTyping = null;
      _transport.onPresence = null;
    }
    _changes.close();
    _typing.close();
    _presence.close();
  }
}
