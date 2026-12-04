import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show pi;
import 'package:shade/features/stickers/repository.dart';
import 'package:shade/core/widgets/avatar_frame.dart';
import 'package:shade/features/v2/presentation/v2_social.dart';
import 'dart:typed_data';

import 'package:fast_rsa/fast_rsa.dart';
import 'package:image/image.dart' as image;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/database/database_service.dart';
import 'package:shade/core/services/crypto_service.dart';
import 'package:shade/core/services/device_v2/crypto.dart';
import 'package:shade/core/services/device_v2/payload.dart';
import 'package:shade/core/services/device_v2/sync.dart';
import 'package:shade/core/services/device_v2/protocol.dart';
import 'package:shade/core/services/device_v2/repository.dart';
import 'package:shade/core/services/device_v2/store.dart';
import 'package:shade/core/services/device_v2/transport.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Полный цикл native-репозитория против реального alpha.mjs: enrollment,
/// сверка genesis, E2EE в обе стороны, replay-дедупликация, доставка, lease.
class _RealNetworkBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _RealNetworkBinding();
  sqfliteFfiInit();

  test('V2ChatRepository completes Android↔Web E2EE cycle with durable storage',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final crypto = CryptoService();
    final kp = await RSA.generate(4096);
    final root = await publicSpki(kp.publicKey);
    final folder = await Directory.systemTemp.createTemp('shade-v2-repo-');
    final db = await DatabaseService.openForTest(
        databaseFactoryFfi, '${folder.path}/db');
    final store = V2Store(db);

    final process = await Process.start(
        'node', ['../server/tools/alpha-native-transport.mjs']);
    final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    final stderr = process.stderr.transform(utf8.decoder).join();
    addTearDown(() async {
      await process.stdin.close();
      final exit = await process.exitCode.timeout(const Duration(seconds: 20),
          onTimeout: () {
        process.kill();
        return -1;
      });
      await lines.cancel();
      expect(exit, 0, reason: await stderr);
      await db.close();
      await folder.delete(recursive: true);
    });
    Future<Map<String, dynamic>> next() async {
      expect(await lines.moveNext().timeout(const Duration(seconds: 90)), true);
      return jsonDecode(lines.current) as Map<String, dynamic>;
    }

    Future<Map<String, dynamic>> request(Map<String, dynamic> value) async {
      process.stdin.writeln(jsonEncode(value));
      final result = await next();
      expect(result['ok'], true, reason: result['error']?.toString());
      return result['result'] as Map<String, dynamic>;
    }

    expect((await next())['ready'], true);
    final init = await request({'action': 'init', 'publicKey': kp.publicKey});
    final web = init['web'] as Map<String, dynamic>;

    final transport = AlphaTransport(init['origin'] as String, crypto);
    transport.sessionCookie = init['nativeCookie'] as String;
    addTearDown(transport.dispose);

    final repo = V2ChatRepository(
        transport: transport,
        crypto: crypto,
        store: store,
        account: 'native_android',
        root: root,
        privateKey: kp.privateKey);
    await repo.load();
    expect(repo.enrolled, false);

    final enrolled = await repo.enrollLegacy(
        recoveryPassphrase: 'synthetic native offline recovery phrase');
    expect(enrolled['revision'], 1);
    expect(repo.enrolled, true);
    final acc = await store.loadAccount('native_android');
    await request({
      'action': 'accept-native',
      'genesis': acc!['genesis'],
      'manifest': (acc['history'] as List).first
    });

    // Сверка genesis digest: верный подтверждает, подменённый отклоняется.
    final webDigest =
        sha256Hex(genesisText(web['genesis'] as Map<String, dynamic>));
    expect(
        () => repo.confirmContact('native_web', 'ab' * 32),
        throwsA(predicate(
            (e) => e.toString().contains('Genesis digest mismatch'))));
    await repo.confirmContact('native_web', null);
    expect((await store.listContacts()).single['confirmed'], false);
    await repo.confirmContact('native_web', webDigest);
    expect((await store.listContacts()).single['confirmed'], true);
    Future<Map<String, dynamic>> profile(String method, String path,
            [Object? body]) =>
        transport.profileRequest(method, path,
            body: body,
            account: repo.account,
            id: repo.session.id,
            privateKey: repo.session.signingPrivateKey);
    await profile('PUT', '/profile/name', {'displayName': 'Тест Android'});
    expect((await profile('GET', '/user/native_android/avatar'))['displayName'],
        'Тест Android');
    final gift = await request({'action': 'web-gift-native'});
    final social = V2Social(repo, db);
    final inventory = await social.load(repo.account, true);
    expect(inventory.gifts.single.id, gift['giftId']);
    final placement =
        Placement(inventory.gifts.single.id, x: 0.2, y: 1, rotation: pi);
    await social.save(inventory.revision, [placement]);
    final savedWall = await social.load(repo.account, true);
    expect(savedWall.wall.single.y, 1);
    expect(savedWall.wall.single.rotation, closeTo(pi, .000001));
    // The phone can keep its local keys while its HTTP cookie expires.
    transport.sessionCookie = null;
    final renewedCookies = <String>[];
    transport.onSessionRenewed = (cookie) async => renewedCookies.add(cookie);
    final source = image.Image(width: 256, height: 256);
    image.fill(source, color: image.ColorRgb8(48, 120, 200));
    await Future.wait([
      social.load(repo.account, true),
      social.profile(repo.account),
    ]);
    expect(renewedCookies, hasLength(1));
    await social.avatar(0, AvatarFrame.silver, true, image.encodeJpg(source));
    final savedAvatar = await social.profile(repo.account);
    expect(savedAvatar.frame, AvatarFrame.silver);
    expect(image.decodeImage(savedAvatar.image!)?.width, 512);

    // Исходящее: outbox → сервер → Web расшифровывает и ACK-ает.
    const toWeb = 'Android → Web через репозиторий 🌍';
    final outgoingId = await repo.sendMessage('native_web', toWeb);
    expect(outgoingId, startsWith('5348414445434f4e4e45435401'));
    expect((await social.connections() as Map)['connections'], isEmpty);
    final opened = await request({'action': 'web-fetch-open'});
    expect(opened['plaintext'], toWeb);
    expect(await store.outboxAll(), isEmpty);
    final outMessages = await repo.getMessages('native_web');
    expect(outMessages.single['direction'], 'out');
    expect(outMessages.single['text'], toWeb);

    // Доставка: подписанный ACK Web-устройства виден через status.
    final delivery = await repo.refreshDelivery([opened['ref'] as String]);
    final devices = delivery.single['devices'] as List;
    expect(devices.single['acknowledgedAt'], isA<int>());

    // Входящее: Web → Android, атомарное сохранение до ACK.
    const toNative = 'Web → Android через репозиторий 🔐';
    await request({'action': 'web-send', 'text': toNative});
    expect(await repo.syncInbox(), 1);
    final nativeConnections = (await social.connections()) as Map;
    final webConnections = await request({'action': 'web-connections'});
    final nativeSeries = (nativeConnections['connections'] as Map)['native_web'];
    expect(nativeSeries, isNull);
    expect((webConnections['connections'] as Map)['native_android'], nativeSeries);
    final all = await repo.getMessages('native_web');
    expect(all.length, 2);
    expect(all.last['text'], toNative);
    expect(all.last['direction'], 'in');
    // Повторный fetch не дублирует историю (replay ID сохранён).
    expect(await repo.syncInbox(), 0);
    expect((await repo.getMessages('native_web')).length, 2);

    // Reply-совместимость с PWA (контракт zcode/pwa-parity).
    final replyRef = opened['ref'] as String;
    await repo.sendMessage('native_web', 'ответ с Android',
        reply: {'ref': replyRef, 'from': 'native_web', 'text': toWeb});
    final openedReply = await request({'action': 'web-fetch-open'});
    expect(openedReply['plaintext'], 'ответ с Android');
    expect((openedReply['reply'] as Map)['ref'], replyRef);
    expect((openedReply['reply'] as Map)['text'], toWeb);
    await request({
      'action': 'web-send',
      'text': 'ответ с Web',
      'reply': {'ref': replyRef, 'from': 'native_android', 'text': toWeb}
    });
    expect(await repo.syncInbox(), 1);
    final withReply = await repo.getMessages('native_web');
    final lastMsg = withReply.last;
    expect(lastMsg['text'], 'ответ с Web');
    expect((lastMsg['reply'] as Map)['from'], 'native_android');
    expect((lastMsg['reply'] as Map)['text'], toWeb);

    // «Удалить у себя»: входящее и исходящее исчезают локально.
    final incomingRef = lastMsg['ref'] as String;
    await repo.deleteLocal(incomingRef);
    expect(
        (await repo.getMessages('native_web'))
            .any((m) => m['ref'] == incomingRef),
        false);
    await repo.deleteLocal(replyRef);
    expect(
        (await repo.getMessages('native_web')).any((m) => m['ref'] == replyRef),
        false);

    // Self-chat («Избранное») против реального сервера: fanout на свои
    // устройства, копия уже сохранена outbox-ом, очередь ACK-ается.
    await repo.sendMessage('native_android', 'заметка себе');
    expect(await repo.syncInbox(), 0);
    final selfMsgs = await repo.getMessages('native_android');
    expect(selfMsgs.single['text'], 'заметка себе');
    expect(selfMsgs.single['direction'], 'out');
    expect(await repo.syncInbox(), 0);

    // Read-ACK (C5): Android отмечает входящее прочитанным — Web-отправитель
    // видит readAt через подписанный status.
    final readTarget = (await repo.getMessages('native_web'))
        .firstWhere((m) => m['direction'] == 'in')['ref'] as String;
    await repo.markRead([readTarget]);
    final webStatus =
        await request({'action': 'web-status', 'ref': readTarget});
    final readDevices =
        (webStatus[readTarget] as List).cast<Map<String, dynamic>>();
    expect(readDevices.single['readAt'], isA<int>());

    // Delete-for-all (C3): Android отзывает своё исходящее — Web видит tombstone.
    final retractTarget = (await repo.getMessages('native_web'))
        .firstWhere((m) => m['direction'] == 'out')['ref'] as String;
    await repo.retractMessage(retractTarget);
    final tombs = await request({'action': 'web-retractions', 'since': 0});
    expect(
        (tombs['retractions'] as List)
            .any((t) => (t as Map)['ref'] == retractTarget),
        true);
    expect(
        (await repo.getMessages('native_web'))
            .firstWhere((m) => m['ref'] == retractTarget)['status'],
        'retracted');

    // Медиа (C4): Android → Web чанками; Web собирает байт-в-байт.
    final photo = Uint8List.fromList(List.generate(70000, (i) => i % 251));
    await repo.sendMedia('native_web', photo);
    final assembled = await request({'action': 'web-fetch-media'});
    expect(assembled['count'], 3);
    expect(base64.decode(assembled['b64'] as String), photo);

    // Web → Android медиа: Dart собирает чанки в изображение.
    final photo2 =
        Uint8List.fromList(List.generate(50000, (i) => (i * 7) % 256));
    await request({'action': 'web-send', 'media': base64.encode(photo2)});
    await repo.syncInbox();
    final images = (await repo.getMessages('native_web'))
        .where((m) => m['isImage'] == true)
        .toList();
    expect(images.length, 2);
    expect(
        images.firstWhere((m) => m['direction'] == 'in')['imageData'], photo2);
    final sync = V2SyncService(repository: repo, database: db);
    addTearDown(sync.dispose);
    final photoPreview =
        (await sync.chats()).singleWhere((chat) => chat.peer == 'native_web');
    expect(photoPreview.lastMediaMime, 'image/jpeg');
    expect(await photoPreview.loadThumbnail?.call(), photo2);

    // An audio attachment is chunked and authenticated exactly like a photo,
    // but the MIME type survives and only the player receives the bytes.
    final clip = Uint8List.fromList(List.generate(36000, (i) => i % 251));
    await repo.sendMedia('native_web', clip, mime: 'audio/mp4');
    final webAudio = await request({'action': 'web-fetch-media'});
    expect(webAudio['mime'], 'audio/mp4');
    expect(base64.decode(webAudio['b64'] as String), clip);
    await request({
      'action': 'web-send',
      'media': base64.encode(clip),
      'mime': 'audio/webm'
    });
    await repo.syncInbox();
    final voicePreview =
        (await sync.chats()).singleWhere((chat) => chat.peer == 'native_web');
    expect(voicePreview.lastMediaMime, 'audio/webm');
    expect(voicePreview.loadThumbnail, isNull);

    const location = '📍 Геопозиция\n55.75000, 37.62000';
    await repo.sendMessage('native_web', location);
    expect(
        (await request({'action': 'web-fetch-open'}))['plaintext'], location);
    await request({'action': 'web-send', 'text': location});
    await repo.syncInbox();

    final conversation = await sync.conversation('native_web');
    final webClip =
        conversation.singleWhere((message) => message.isVoice && !message.mine);
    expect(webClip.mediaMime, 'audio/webm');
    expect(webClip.isImage, false);
    expect(webClip.imageData, clip);
    expect(conversation.where((message) => message.text == location),
        hasLength(2));

    final target = webClip.reactionRef;
    final reactionId =
        await repo.sendMessage('native_web', encodeChatReaction(target, '👍'));
    expect(reactionId, isNot(startsWith('5348414445434f4e4e45435401')));
    final webReaction =
        await request({'action': 'web-fetch-open', 'target': target});
    expect(webReaction['reaction'], {'target': target, 'emoji': '👍'});
    expect(webReaction['projected'], {'peerReaction': '👍'});
    final unreadBefore = (await store.unreadCounts())['native_web'];
    await request(
        {'action': 'web-send', 'text': encodeChatReaction(target, '🔥')});
    await repo.syncInbox();
    final reacted = (await sync.conversation('native_web'))
        .singleWhere((message) => message.reactionRef == target);
    expect(reacted.myReaction, '👍');
    expect(reacted.peerReaction, '🔥');
    expect((await store.unreadCounts())['native_web'], unreadBefore);
    await request(
        {'action': 'web-send', 'text': encodeChatReaction(target, null)});
    await repo.syncInbox();
    final afterRemoval = await sync.conversation('native_web');
    expect(
        afterRemoval
            .singleWhere((message) => message.reactionRef == target)
            .peerReaction,
        isNull);
    expect(afterRemoval, hasLength(conversation.length));

    // Продление lease и отправка после него.
    await repo.renewLease(force: true);
    final renewed = await store.loadAccount('native_android');
    expect((renewed!['history'] as List).length, 2);
    expect((renewed['checkpoint'] as Map)['revision'], 2);
    await repo.sendMessage('native_web', 'после продления lease');
    final opened2 = await request({'action': 'web-fetch-open'});
    expect(opened2['plaintext'], 'после продления lease');

    // Recovery-пакет сохранён и разблокируется той же фразой.
    final recovery = renewed['recovery'] as Map<String, dynamic>;
    final v2 = DeviceV2Crypto(crypto);
    final pem = await v2.unlockRecoveryBackup(
        recovery,
        'synthetic native offline recovery phrase',
        renewed['genesis'] as Map<String, dynamic>);
    expect(pem, contains('BEGIN PRIVATE KEY'));
  }, timeout: const Timeout(Duration(minutes: 6)));
}
