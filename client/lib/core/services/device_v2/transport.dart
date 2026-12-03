/// HTTP/Socket.IO транспорт device-v2 для native-клиента (альфа-процесс).
///
/// Порт транспортной части client/web/alpha-client.mjs: cookie-сессия Google,
/// одноразовый challenge + RSA-PSS proof на каждую операцию, Socket.IO только
/// как wake-up hints (потерянные hints чинятся подписанным fetch при reconnect
/// и периодическим опросом). Production server.js (v1) не затрагивается.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:socket_io_client/socket_io_client.dart' as io;

import '../crypto_service.dart';
import 'protocol.dart';

class AlphaTransportException implements Exception {
  final int status;
  final String code;
  AlphaTransportException(this.status, this.code);
  @override
  String toString() => 'AlphaTransportException($status, $code)';
}

class AlphaTransport {
  final String origin;
  final CryptoService crypto;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);

  /// Для восстановленной сессии или тестового fixture; в production cookie
  /// выдаётся сервером после проверки Google.
  String? sessionCookie;
  Future<void> Function(String cookie)? onSessionRenewed;
  Future<void>? _sessionRenewal;

  Future<T> _withDeviceSession<T>(String account, String id, String privateKey,
      Future<T> Function() request) async {
    final cookie = sessionCookie;
    try {
      return await request();
    } on AlphaTransportException catch (error) {
      if (error.code != 'login_required' || _disposed || _loggingOut) rethrow;
      if (_sessionRenewal != null || sessionCookie == cookie) {
        await (_sessionRenewal ??=
            _renewSession(account, id, privateKey).whenComplete(() {
          _sessionRenewal = null;
        }));
      }
      return request();
    }
  }

  Future<void> _renewSession(
      String account, String id, String privateKey) async {
    final result = await deviceSession(account, id, privateKey);
    final cookie = sessionCookie;
    check(result['account'] == account && cookie != null,
        'Device session did not renew');
    if (!_disposed) await onSessionRenewed?.call(cookie!);
  }

  io.Socket? _socket;
  Timer? _pollTimer;
  Timer? _reconnectTimer;
  bool _disposed = false;
  bool _connecting = false;
  bool _loggingOut = false;
  ({String account, String id, String privateKey})? _socketIdentity;
  final _watchedPeers = <String>{};
  Timer? _socketDeadline;
  int _socketFailures = 0;
  DateTime? _retryAfter;

  /// Вызывается при hint inbox/receipts/retracted, reconnect и каждом периоде
  /// опроса. Владелец (репозиторий) выполняет подписанный fetch/receipts сам.
  void Function()? onWake;

  /// Typing/presence hints (контракт C2): только между аккаунтами с перепиской.
  void Function(String account, int until)? onTyping;
  void Function(String account, bool online)? onPresence;

  AlphaTransport(this.origin, this.crypto) {
    final uri = Uri.parse(origin);
    check(
        uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                ['localhost', '127.0.0.1', '[::1]'].contains(uri.host)),
        'HTTPS origin required');
    check(origin == uri.origin, 'Invalid origin');
  }

  bool get hasSession => sessionCookie != null;

  Future<dynamic> _send(String method, String path,
      {Object? body, String? deviceAuth}) async {
    if (_retryAfter?.isAfter(DateTime.now()) == true &&
        path == '/api/v2/challenge') {
      throw AlphaTransportException(429, 'rate_limited');
    }
    final request = await _client.openUrl(method, Uri.parse('$origin$path'));
    request.headers.set('Content-Type', 'application/json');
    request.headers.set('Origin', origin);
    if (deviceAuth != null) request.headers.set('x-device-auth', deviceAuth);
    if (sessionCookie != null) request.headers.set('Cookie', sessionCookie!);
    if (body != null) request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close().timeout(const Duration(seconds: 25),
        onTimeout: () {
      request.abort();
      throw const HttpException('Server response timed out');
    });
    for (final cookie in response.cookies) {
      if (cookie.name == 'shade-alpha' || cookie.name == '__Host-shade-alpha') {
        sessionCookie = '${cookie.name}=${cookie.value}';
      }
    }
    final text = await response
        .timeout(const Duration(seconds: 25))
        .transform(utf8.decoder)
        .join();
    if (response.statusCode == 429) {
      final seconds =
          int.tryParse(response.headers.value('retry-after') ?? '') ?? 15;
      _retryAfter =
          DateTime.now().add(Duration(seconds: seconds.clamp(1, 3600)));
      throw AlphaTransportException(429, 'rate_limited');
    }
    dynamic decoded;
    try {
      decoded = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      throw AlphaTransportException(response.statusCode, 'invalid_response');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final code = decoded is Map && decoded['error'] is String
          ? decoded['error'] as String
          : 'http_${response.statusCode}';
      throw AlphaTransportException(response.statusCode, code);
    }
    return decoded;
  }

  Future<void> registerAccount(Map<String, dynamic> genesis,
      Map<String, dynamic> manifest, Map<String, dynamic> proof,
      {Map<String, dynamic>? recoveryBackup}) async {
    await _send('POST', '/api/v2/register', body: {
      'genesis': genesis,
      'manifest': manifest,
      'proofs': [proof],
      if (recoveryBackup != null) 'recoveryBackup': recoveryBackup,
    });
  }

  Future<Map<String, dynamic>?> cloudRecoveryPackage() async {
    try {
      final result =
          await _send('GET', '/api/v2/recovery-backup') as Map<String, dynamic>;
      return result['package'] as Map<String, dynamic>?;
    } on AlphaTransportException catch (error) {
      // Existing installations may use a server from before cloud recovery.
      if (error.status == 404) return null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> session() async =>
      await _send('GET', '/api/session') as Map<String, dynamic>;

  /// Вход владением исходного RSA v1 (для nickname-only аккаунтов при
  /// миграции): одноразовый nonce + подпись requestText исходным ключом.
  Future<String> legacyChallenge(String account) async => (await _send(
      'POST', '/api/v2/session/legacy-challenge',
      body: {'account': account}) as Map<String, dynamic>)['nonce'] as String;

  Future<Map<String, dynamic>> legacySession(
          String account, String nonce, String proof) async =>
      await _send('POST', '/api/v2/session/legacy',
              body: {'account': account, 'nonce': nonce, 'proof': proof})
          as Map<String, dynamic>;

  /// Bootstrap device-сессии подключённого устройства (контракт
  /// /api/v2/session/device): sessionless challenge сервер разрешает только
  /// для operationDigest('device-session'); одноразовый nonce привязан к
  /// account+id+operation, proof подписан ключом устройства из ростера.
  Future<Map<String, dynamic>> deviceSession(
      String account, String id, String privateKey) async {
    final operation = operationDigest('device-session', null);
    final challenge = await _send('POST', '/api/v2/challenge',
            body: {'account': account, 'id': id, 'operation': operation})
        as Map<String, dynamic>;
    final nonce = challenge['nonce'] as String;
    final proof = await crypto.signData(
        requestText(account, id, nonce, operation), privateKey);
    return await _send('POST', '/api/v2/session/device', body: {
      'account': account,
      'id': id,
      'nonce': nonce,
      'proof': proof
    }) as Map<String, dynamic>;
  }

  /// Recovery-сессия (PRF_RECOVERY_BLOCKER §3): одноразовый nonce, привязанный
  /// к аккаунту — устройство не требуется, ростер мог быть полностью утрачен.
  Future<String> recoveryChallenge(String account) async => (await _send(
      'POST', '/api/v2/session/recovery-challenge',
      body: {'account': account}) as Map<String, dynamic>)['nonce'] as String;

  /// Вход независимым recovery-ключом: proof подписан над requestText с
  /// operationDigest('recovery-session', genesisDigest) и одноразовым nonce.
  /// Сервер сверяет принесённый genesis с хранимым и выдаёт короткоживущую
  /// recovery-cookie (разрешены только directory/install).
  Future<Map<String, dynamic>> recoverySession(String account,
          Map<String, dynamic> genesis, String nonce, String proof) async =>
      await _send('POST', '/api/v2/session/recovery', body: {
        'account': account,
        'genesis': genesis,
        'nonce': nonce,
        'proof': proof
      }) as Map<String, dynamic>;

  /// Операция под recovery-сессией: auth несёт только account — device-proof
  /// не требуется, authority подтверждается recovery-подписью манифеста внутри
  /// verifyHistory. Сервер разрешает только directory и install.
  Future<dynamic> recoveryOperation(String op, Object? body,
          {required String account}) async =>
      await _send('POST', '/api/v2/operation', body: {
        'op': op,
        'body': body,
        'auth': {'account': account}
      });

  /// Одноразовый nonce для входа через Google ID token (защита от replay):
  /// клиент передаёт его в google_sign_in initialize(nonce:), сервер сверяет
  /// claim nonce в токене и потребляет nonce безвозвратно.
  Future<String> fetchLoginNonce() async =>
      (await _send('GET', '/api/v2/session/nonce')
          as Map<String, dynamic>)['nonce'] as String;

  /// Вход native через Google ID token (google_sign_in plugin с serverClientId
  /// alpha-процесса). Сервер проверяет token тем же googleProfile, что и code flow.
  Future<Map<String, dynamic>> loginWithGoogleIdToken(
          String idToken, String nonce) async =>
      await _send('POST', '/api/v2/session/google',
          body: {'idToken': idToken, 'nonce': nonce}) as Map<String, dynamic>;

  Future<void> logout() async {
    _loggingOut = true;
    final identity = _socketIdentity;
    _socketIdentity = null;
    _disconnectSocket();
    try {
      await _sessionRenewal;
      try {
        await _send('POST', '/api/logout');
      } on AlphaTransportException catch (error) {
        if (error.code != 'login_required') rethrow;
      }
      sessionCookie = null;
    } catch (_) {
      if (!_disposed) {
        _socketIdentity = identity;
        _scheduleReconnect();
      }
      rethrow;
    } finally {
      _loggingOut = false;
    }
  }

  Future<Map<String, dynamic>> register(Map<String, dynamic> genesis,
          Map<String, dynamic> manifest, List<dynamic> proofs) async =>
      await _send('POST', '/api/v2/register', body: {
        'genesis': genesis,
        'manifest': manifest,
        'proofs': proofs
      }) as Map<String, dynamic>;

  Future<Map<String, dynamic>> legacyEnrollment(
          Map<String, dynamic> genesis, Map<String, dynamic> manifest) async =>
      await _send('POST', '/api/v2/legacy-enrollment',
              body: {'genesis': genesis, 'manifest': manifest})
          as Map<String, dynamic>;

  /// RSA-rotation (v1 RSA-2048 → v2 RSA-4096): одноразовый nonce и fingerprint
  /// старого корня. Сервер отдаёт их только для prepared rotation_required.
  Future<Map<String, dynamic>> rotationChallenge(String account) async =>
      await _send('POST', '/api/v2/session/rotation-challenge',
          body: {'account': account}) as Map<String, dynamic>;

  /// Enrollment новой идентичности с аттестацией, подписанной СТАРЫМ ключом.
  Future<Map<String, dynamic>> legacyRotation(
          String account,
          String nonce,
          Map<String, dynamic> attestation,
          Map<String, dynamic> genesis,
          Map<String, dynamic> manifest) async =>
      await _send('POST', '/api/v2/legacy-rotation', body: {
        'account': account,
        'nonce': nonce,
        'attestation': attestation,
        'genesis': genesis,
        'manifest': manifest
      }) as Map<String, dynamic>;

  Future<Map<String, dynamic>> _proof(
      String operation, String account, String id, String privateKey) async {
    final challenge = await _send('POST', '/api/v2/challenge',
            body: {'account': account, 'id': id, 'operation': operation})
        as Map<String, dynamic>;
    final nonce = challenge['nonce'] as String;
    final proof = await crypto.signData(
        requestText(account, id, nonce, operation), privateKey);
    return {'account': account, 'id': id, 'nonce': nonce, 'proof': proof};
  }

  Future<Map<String, dynamic>> profileRequest(String method, String path,
      {Object? body,
      required String account,
      required String id,
      required String privateKey}) async {
    final digest = operationDigest(
        'stickers', {'method': method, 'path': path, 'body': body});
    return _withDeviceSession(account, id, privateKey, () async {
      final proof = await _proof(digest, account, id, privateKey);
      return await _send(method, '/api/v2$path',
          body: body, deviceAuth: jsonEncode(proof)) as Map<String, dynamic>;
    });
  }

  Future<dynamic> operation(String op, Object? body,
      {required String account,
      required String id,
      required String privateKey}) async {
    final operation = operationDigest(
        op,
        op == 'send'
            ? sha256Hex(messageText(body as Map<String, dynamic>))
            : body);
    return _withDeviceSession(
        account,
        id,
        privateKey,
        () async => _send('POST', '/api/v2/operation', body: {
              'op': op,
              'body': body,
              'auth': await _proof(operation, account, id, privateKey)
            }));
  }

  Future<List<dynamic>> fetch(
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('fetch', null,
          account: account, id: id, privateKey: privateKey) as List<dynamic>;

  Future<Map<String, dynamic>> send(Map<String, dynamic> message,
          {required String privateKey}) async =>
      await operation('send', message,
          account: message['from'] as String,
          id: message['deviceId'] as String,
          privateKey: privateKey) as Map<String, dynamic>;

  Future<Map<String, dynamic>> ack(List<String> refs,
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('ack', refs,
          account: account,
          id: id,
          privateKey: privateKey) as Map<String, dynamic>;

  Future<Map<String, dynamic>> status(List<String> refs,
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('status', refs,
          account: account,
          id: id,
          privateKey: privateKey) as Map<String, dynamic>;

  Future<Map<String, dynamic>> read(List<String> refs,
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('read', refs,
          account: account,
          id: id,
          privateKey: privateKey) as Map<String, dynamic>;

  Future<Map<String, dynamic>> retract(List<String> refs,
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('retract', refs,
          account: account,
          id: id,
          privateKey: privateKey) as Map<String, dynamic>;

  Future<List<dynamic>> retractions(
          {int since = 0,
          required String account,
          required String id,
          required String privateKey}) async =>
      (await operation('retractions', {'since': since},
          account: account,
          id: id,
          privateKey: privateKey))['retractions'] as List<dynamic>;

  /// One-way мост v1: недошедшие offline-сообщения v1 для переведённого
  /// аккаунта. Ciphertext {k,d} зашифрован исходным RSA (primary) — сервер
  /// его не расшифровывает. ACK идемпотентен по v1 message ID.
  Future<List<dynamic>> legacyInbox(
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('legacy.inbox', null,
          account: account, id: id, privateKey: privateKey) as List<dynamic>;

  Future<Map<String, dynamic>> legacyAck(List<String> ids,
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('legacy.ack', ids,
          account: account,
          id: id,
          privateKey: privateKey) as Map<String, dynamic>;

  Future<Map<String, dynamic>> directory(String targetAccount,
      {required String account,
      required String id,
      required String privateKey}) async {
    try {
      return await operation('directory.by_id', targetAccount,
          account: account,
          id: id,
          privateKey: privateKey) as Map<String, dynamic>;
    } on AlphaTransportException catch (error) {
      if (error.code != 'operation_rejected') rethrow;
      return await operation('directory', targetAccount,
          account: account,
          id: id,
          privateKey: privateKey) as Map<String, dynamic>;
    }
  }

  Future<List<dynamic>> users(
          {required String account,
          required String id,
          required String privateKey}) async =>
      await operation('users', null,
          account: account, id: id, privateKey: privateKey) as List<dynamic>;

  Future<Map<String, dynamic>> install(Map<String, dynamic> manifest,
      {List<dynamic> proofs = const [],
      Map<String, dynamic>? genesis,
      required String account,
      required String id,
      required String privateKey}) async {
    // Порядок ключей тела фиксирован: digest считается по тому же JSON.
    final body = <String, dynamic>{
      'manifest': manifest,
      'proofs': proofs,
      if (genesis != null) 'genesis': genesis
    };
    return await operation('install', body,
        account: account,
        id: id,
        privateKey: privateKey) as Map<String, dynamic>;
  }

  /// Socket.IO с одноразовым device-proof; nonce не переиспользуется при
  /// reconnect — каждое подключение получает свежий proof.
  Future<void> connectSocket(
      {required String account,
      required String id,
      required String privateKey}) async {
    if (_disposed) return;
    _socketIdentity ??= (account: account, id: id, privateKey: privateKey);
    await _openSocket();
  }

  /// Replace the previous route after the OS may have suspended networking.
  void resumeSocket() {
    if (_socketIdentity == null || _connecting) return;
    _disconnectSocket();
    unawaited(_openSocket());
  }

  Future<void> _openSocket() async {
    final identity = _socketIdentity;
    if (_disposed || identity == null || _connecting || _socket != null) return;
    _connecting = true;
    final (:account, :id, :privateKey) = identity;
    try {
      final operation = operationDigest('socket', null);
      final challenge = await _withDeviceSession(
          account,
          id,
          privateKey,
          () async => await _send('POST', '/api/v2/challenge',
                  body: {'account': account, 'id': id, 'operation': operation})
              as Map<String, dynamic>);
      final nonce = challenge['nonce'] as String;
      final proof = await crypto.signData(
          requestText(account, id, nonce, operation), privateKey);
      if (_disposed || _socketIdentity != identity) return;
      final socket = io.io(
          origin,
          io.OptionBuilder()
              .setTransports(['websocket'])
              .disableAutoConnect()
              .disableReconnection()
              .enableForceNew()
              .setTimeout(12000)
              .setAuth({
                'account': account,
                'id': id,
                'nonce': nonce,
                'proof': proof
              })
              .setExtraHeaders(
                  {if (sessionCookie != null) 'Cookie': sessionCookie!})
              .build());
      _socket = socket;
      socket.on('inbox', (_) => onWake?.call());
      socket.on('receipts', (_) => onWake?.call());
      socket.on('retracted', (_) => onWake?.call());
      socket.on('typing', (data) {
        if (data is Map &&
            data['account'] is String &&
            accountPattern.hasMatch(data['account'] as String) &&
            data['until'] is int) {
          onTyping?.call(data['account'] as String, data['until'] as int);
        }
      });
      socket.on('presence', (data) {
        if (data is Map &&
            _watchedPeers.contains(data['account']) &&
            data['online'] is bool) {
          onPresence?.call(data['account'] as String, data['online'] as bool);
        }
      });
      void failed(dynamic _) {
        if (!identical(_socket, socket)) return;
        _disconnectSocket();
        _scheduleReconnect();
      }

      socket.onConnect((_) {
        _socketDeadline?.cancel();
        _socketFailures = 0;
        for (final peer in _watchedPeers) {
          socket.emit('watch', {'peer': peer});
        }
        onWake?.call();
      });
      socket.onDisconnect(failed);
      socket.onConnectError(failed);
      _socketDeadline = Timer(const Duration(seconds: 15), () => failed(null));
      socket.connect();
    } catch (_) {
      if (_socketIdentity == identity) {
        _disconnectSocket();
        _scheduleReconnect();
      }
    } finally {
      _connecting = false;
    }
  }

  void watch(String peer) {
    final socket = _socket;
    if (_watchedPeers.add(peer) && socket?.connected == true) {
      socket!.emit('watch', {'peer': peer});
    }
  }

  void unwatch(String peer) {
    final socket = _socket;
    if (_watchedPeers.remove(peer) && socket?.connected == true) {
      socket!.emit('unwatch', {'peer': peer});
    }
  }

  void sendTyping(String peer) {
    final socket = _socket;
    if (socket?.connected == true) socket!.emit('typing', {'peer': peer});
  }

  void _scheduleReconnect() {
    if (_disposed ||
        _socketIdentity == null ||
        _reconnectTimer?.isActive == true) return;
    final backoff = Duration(seconds: (1 << _socketFailures).clamp(1, 30));
    if (_socketFailures < 5) _socketFailures++;
    final rateLimit = _retryAfter?.difference(DateTime.now());
    _reconnectTimer = Timer(
      rateLimit != null && rateLimit > backoff ? rateLimit : backoff,
      () => unawaited(_openSocket()),
    );
  }

  /// Периодический подписанный fetch чинит потерянные socket hints.
  void startPolling({Duration interval = const Duration(seconds: 15)}) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(interval, (_) => onWake?.call());
  }

  void _disconnectSocket() {
    _reconnectTimer?.cancel();
    _socketDeadline?.cancel();
    final socket = _socket;
    _socket = null;
    if (socket == null) return;
    socket.dispose();
    if (!_disposed) {
      for (final peer in _watchedPeers) {
        onPresence?.call(peer, false);
        onTyping?.call(peer, 0);
      }
    }
  }

  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _disconnectSocket();
    _client.close(force: true);
  }
}
