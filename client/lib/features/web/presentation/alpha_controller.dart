import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:shade/core/data/chat_connections.dart';
import 'package:shade/core/data/shade_drafts.dart';
import 'package:shade/core/widgets/avatar_frame.dart';

/// Presentation-only projection. The existing JS client owns keys, encrypted
/// storage, transport, queue and recipient acknowledgements.
class AlphaController extends ChangeNotifier {
  AlphaController(this.dispatch) {
    connections = ChatConnections(() => dispatch('chat.connections', const {}))
      ..addListener(notifyListeners);
  }

  late final ChatConnections connections;
  ShadeDrafts _drafts = ShadeDrafts();
  ShadeDrafts get drafts => _drafts;

  @override
  void dispose() {
    connections.dispose();
    _drafts.dispose();
    super.dispose();
  }

  final Future<Object?> Function(String action, Map<String, dynamic> payload)
      dispatch;
  (String, Future<Uint8List?>)? _avatar;
  final Map<String, (String, Uint8List?)> _peerAvatars = {};
  Map<String, dynamic> data = {};
  String get account => data['account'] as String? ?? '';
  String? get selected => data['selected'] as String?;
  String get connection => data['connection'] as String? ?? 'Переподключение…';
  bool get connected => data['connected'] == true;
  List<Map<String, dynamic>> _peers = const [];
  final _peerInfo = <String, Map<String, dynamic>>{};
  List<Map<String, dynamic>> get peers => _peers;
  Map<String, dynamic>? peerInfo(String account) => _peerInfo[account];
  List<Map<String, dynamic>> _messages = const [];
  final _byPeer = <String, List<Map<String, dynamic>>>{};
  final _unread = <String, int>{};
  List<Map<String, dynamic>> get messages => _messages;
  List<Map<String, dynamic>> get devices => _maps(data['devices']);
  Map<String, dynamic> get notes =>
      Map<String, dynamic>.from(data['notes'] as Map? ?? {});
  Map<String, dynamic> get profile =>
      Map<String, dynamic>.from(data['profile'] as Map? ?? {});
  AvatarFrame get profileFrame {
    final name = profile['frame'];
    return AvatarFrame.values.firstWhere((frame) => frame.name == name,
        orElse: () => AvatarFrame.none);
  }
  // Key card presentation data (public material): identicon seed + genesis
  // digest, projected by alpha-ui.mjs; null until the vault is unlocked.
  Map<String, dynamic>? get key => data['key'] == null
      ? null
      : Map<String, dynamic>.from(data['key'] as Map);
  String get platform => data['platform'] as String? ?? 'desktop';
  // Проекция экрана восстановления (mode:'recovery'): шаги, имя файла и
  // честные ошибки из JS-ядра. Пакет, ключи и фразы в проекцию не попадают.
  Map<String, dynamic>? get recovery => data['mode'] == 'recovery'
      ? Map<String, dynamic>.from(data['recovery'] as Map? ?? {})
      : null;
  // Populates only when the relay starts returning the Google email in
  // /api/session (server-side gap tracked for Qwen).
  String? get email => data['email'] as String?;
  Map<String, dynamic> get typing =>
      Map<String, dynamic>.from(data['typing'] as Map? ?? {});
  Map<String, dynamic> get presence =>
      Map<String, dynamic>.from(data['presence'] as Map? ?? {});
  List<String> peerAliases(String account) {
    for (final peer in peers) {
      if (peer['account'] == account) {
        return (peer['aliases'] as List?)?.cast<String>() ?? const [];
      }
    }
    return const [];
  }

  String? peerHandle(String account) {
    for (final peer in peers) {
      if (peer['account'] == account && peer.containsKey('handle')) {
        return peer['handle'] as String?;
      }
    }
    return account;
  }

  String peerName(String account) {
    if (account == this.account) return 'Избранное';
    final name = peerInfo(account)?['name'] as String?;
    return name == null || name.isEmpty ? account : name;
  }

  Future<void> act(String action, [Map<String, dynamic> payload = const {}]) =>
      dispatch(action, payload);
  // The hero and all frame thumbnails share a single bridge request, even
  // for accounts with no uploaded photo (a digest can map to null).
  Future<Uint8List?> avatarImage(String digest) async {
    if (digest.isEmpty) return null;
    final cached = _avatar;
    if (cached != null && cached.$1 == digest) return cached.$2;
    final pending = _readAvatar();
    _avatar = (digest, pending);
    try {
      return await pending;
    } catch (_) {
      if (_avatar?.$2 == pending) _avatar = null;
      rethrow;
    }
  }

  Future<Uint8List?> _readAvatar() async {
    final owner = account;
    final result = (await dispatch('profile.avatar', const {})) as Map?;
    if (owner != account) return null;
    final image = result?['image'] as String?;
    return image == null ? null : base64Decode(image);
  }

  // Peer avatars resolve through the v2 profile adapter, cached per account
  // and keyed by the projected digest.
  Future<Uint8List?> peerAvatarBytes(String account, String digest) async {
    if (digest.isEmpty) return null;
    final cached = _peerAvatars[account];
    if (cached != null && cached.$1 == digest) return cached.$2;
    final result =
        (await dispatch('peer.avatar', {'account': account})) as Map?;
    final image = result?['image'] as String?;
    final bytes = image == null ? null : base64Decode(image);
    _peerAvatars[account] = (digest, bytes);
    return bytes;
  }

  AvatarFrame? peerFrame(String account) {
    final digest = _peerAvatars[account]?.$1;
    if (digest == null || digest.isEmpty) return null;
    return AvatarFrame.values.firstWhere(
        (f) =>
            f.name ==
            (peers
                    .where((p) => p['account'] == account)
                    .map((p) => p['frame'] as String?)
                    .firstWhere((f) => f != null, orElse: () => null) ??
                'none'),
        orElse: () => AvatarFrame.none);
  }

  Map<String, dynamic> get positions =>
      Map<String, dynamic>.from(data['positions'] as Map? ?? {});
  Map<String, dynamic> get readUntil =>
      Map<String, dynamic>.from(data['readUntil'] as Map? ?? {});
  static List<Map<String, dynamic>> _maps(dynamic value) =>
      (value as List? ?? [])
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();
  void apply(Map<String, dynamic> value) {
    if (value['account'] != data['account'] ||
        (value['mode'] == 'recovery' && data['mode'] != 'recovery')) {
      _avatar = null;
      _drafts.dispose();
      _drafts = ShadeDrafts();
    }
    final retainMessages = value['messagesUnchanged'] == true &&
        value['account'] == data['account'] &&
        !value.containsKey('messages');
    final reconnecting = value['connected'] == true && !connected;
    data = value;
    _peers = List.unmodifiable(_maps(value['peers']));
    _peerInfo.clear();
    for (final peer in _peers) {
      final id = peer['account'];
      if (id is String) _peerInfo.putIfAbsent(id, () => peer);
    }
    connections.setAccount(account);
    if (!retainMessages || reconnecting) connections.schedule();
    if (!retainMessages) {
      _messages = List.unmodifiable(_maps(data['messages']));
      _byPeer.clear();
      for (final message in _messages) {
        final from = message['from'];
        final to = message['to'];
        final peer = from == account ? to : from;
        if (peer is String && (to == account || from == account)) {
          (_byPeer[peer] ??= []).add(message);
        }
      }
      for (final entry in _byPeer.entries) {
        entry.value.sort(
            (a, b) => (a['createdAt'] as num).compareTo(b['createdAt'] as num));
      }
    }
    _unread.clear();
    notifyListeners();
  }

  List<Map<String, dynamic>> conversation(String peer) =>
      _byPeer[peer] ?? const [];

  int unread(String peer) => _unread.putIfAbsent(peer, () {
        final marks = data['readUntil'] as Map?;
        final until = (marks?[peer] as num?) ?? 0;
        var count = 0;
        final messages = conversation(peer);
        for (var index = messages.length - 1; index >= 0; index--) {
          final message = messages[index];
          if ((message['createdAt'] as num) <= until) break;
          if (message['from'] == peer) count++;
        }
        return count;
      });
  bool pinned(String peer) =>
      peers.any((p) => p['account'] == peer && p['pinned'] == true);
  // TOFU-контакт закреплён автоматически, но отпечаток ещё не сверен вручную.
  bool unverified(String peer) =>
      peers.any((p) => p['account'] == peer && p['unverified'] == true);
  static int acknowledgements(Map<String, dynamic> m) =>
      _maps(m['devices']).where((d) => d['acknowledgedAt'] != null).length;
  static int reads(Map<String, dynamic> m) =>
      _maps(m['devices']).where((d) => d['readAt'] != null).length;
  static String status(Map<String, dynamic> m) {
    if (reads(m) > 0) return 'read';
    return acknowledgements(m) > 0
        ? 'delivered'
        : switch (m['status']) {
            'queued' => 'queued',
            'blocked' => 'blocked',
            _ => 'sent'
          };
  }

  static String delivery(Map<String, dynamic> m) {
    if (m['status'] == 'received') {
      return m['readAt'] != null ? 'Прочитано' : 'Получено на это устройство';
    }
    final confirmed = acknowledgements(m), total = _maps(m['devices']).length;
    final read = reads(m);
    if (confirmed > 0) {
      if (read > 0) return 'Прочитано: $read/$total устройств';
      return 'Доставлено: $confirmed/$total устройств';
    }
    return switch (m['status']) {
      'queued' => 'В очереди на этом устройстве',
      'accepted' => 'На сервере · ожидает ACK устройства',
      'blocked' => 'Отправка заблокирована · сохранено для проверки',
      _ => 'Ожидает подтверждения',
    };
  }
}
