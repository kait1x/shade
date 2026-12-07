import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fast_rsa/fast_rsa.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shade/core/database/database_service.dart';
import 'package:shade/core/services/crypto_service.dart';
import 'package:shade/core/services/device_v2/crypto.dart';
import 'package:shade/core/services/device_v2/protocol.dart';
import 'package:shade/core/services/device_v2/repository.dart';
import 'package:shade/core/services/device_v2/store.dart';
import 'package:shade/core/services/device_v2/transport.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Миграционные тесты клиента: crash-safe legacy-enrollment с долговечным
/// журналом, перенятие серверного каталога после сбоя, one-way мост v1-очереди
/// и аддитивная schema-миграция v9→v10. Синтетические данные; реальный alpha
/// запускается локально через tools/alpha-native-transport.mjs.
class _RealNetworkBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

/// Имитация сбоя сети ПОСЛЕ коммита enrollment на сервере: ответ не доходит,
/// сессионная проверка тоже недоступна. Журнал должен позволить повтор.
class _CrashAfterCommitTransport extends AlphaTransport {
  _CrashAfterCommitTransport(super.origin, super.crypto);
  bool crashed = false;

  @override
  Future<Map<String, dynamic>> legacyEnrollment(
      Map<String, dynamic> genesis, Map<String, dynamic> manifest) async {
    await super.legacyEnrollment(genesis, manifest);
    crashed = true;
    throw AlphaTransportException(500, 'simulated_network_drop');
  }

  @override
  Future<Map<String, dynamic>> session() async {
    if (crashed) throw AlphaTransportException(503, 'simulated_offline');
    return super.session();
  }
}

void main() {
  _RealNetworkBinding();
  sqfliteFfiInit();

  test('clean native registration persists the first device and recovery package', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final folder = await Directory.systemTemp.createTemp('shade-native-signup-');
    final db = await DatabaseService.openForTest(databaseFactoryFfi, '${folder.path}/db');
    addTearDown(() async {
      await db.close();
      await folder.delete(recursive: true);
    });
    final process = await Process.start('node', ['../server/tools/alpha-native-transport.mjs']);
    final lines = StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    final errors = process.stderr.drain<void>();
    addTearDown(() async {
      await process.stdin.close();
      expect(await process.exitCode.timeout(const Duration(seconds: 10)), 0);
      await lines.cancel();
      await errors;
    });
    expect(await lines.moveNext(), isTrue);
    process.stdin.writeln(jsonEncode({'action': 'init-registration'}));
    expect(await lines.moveNext().timeout(const Duration(seconds: 15)), isTrue);
    final fixture = jsonDecode(lines.current) as Map<String, dynamic>;
    expect(fixture['ok'], isTrue, reason: fixture['error']?.toString());
    final info = fixture['result'] as Map<String, dynamic>;
    final crypto = CryptoService();
    final transport = AlphaTransport(info['origin'] as String, crypto);
    transport.sessionCookie = info['cookie'] as String;
    addTearDown(transport.dispose);
    final store = V2Store(db);
    V2ChatRepository repository() => V2ChatRepository.pairing(
        transport: transport, crypto: crypto, store: store, account: 'native_fresh');
    expect((await transport.session())['account'], isNull);
    const phrase = 'synthetic recovery phrase for native registration';
    final package = await repository().registerNewAccount(phrase);
    expect((await transport.session())['account'], 'native_fresh');
    final restored = repository();
    await restored.load();
    expect(restored.enrolled, isTrue);
    expect(restored.session.id, isNot('primary'));
    expect(restored.session.encryptionKey, isNot(restored.session.signingKey));
    expect(package['genesis'], restored.accountSnapshot!['genesis']);
    expect(package['backup'], restored.accountSnapshot!['recovery']);
    expect(await store.loadEnrollmentJournal('native_fresh'), isNull);
    await transport.deviceSession('native_fresh', restored.session.id, restored.session.signingPrivateKey);
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('schema v9→v10 upgrade preserves history and adds enrollment journal',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final folder = await Directory.systemTemp.createTemp('shade-v10-');
    final path = '${folder.path}/db';
    var db = await DatabaseService.openForTest(databaseFactoryFfi, path,
        schemaVersion: 9);
    final old = V2Store(db);
    await old.saveAccount(
        account: 'upgrade_user',
        root: 'cm9vdA==',
        genesis: {'version': 2},
        history: [
          {'revision': 1}
        ],
        checkpoint: {'revision': 1},
        sessionId: 'primary');
    await db.close();

    db = await DatabaseService.openForTest(databaseFactoryFfi, path);
    final store = V2Store(db);
    final acc = await store.loadAccount('upgrade_user');
    expect(acc, isNotNull, reason: 'v9 account must survive the upgrade');
    expect(acc!['sessionId'], 'primary');

    await store.saveEnrollmentJournal(
        account: 'upgrade_user',
        root: 'cm9vdA==',
        genesis: {'version': 2, 'account': 'upgrade_user'},
        manifest: {'revision': 1},
        recoveryBackup: {'version': 2, 'ciphertext': 'encrypted-only'});
    final journal = await store.loadEnrollmentJournal('upgrade_user');
    expect(journal!['phase'], 'prepared');
    expect((journal['recoveryBackup'] as Map)['ciphertext'], 'encrypted-only');
    await store.deleteEnrollmentJournal('upgrade_user');
    expect(await store.loadEnrollmentJournal('upgrade_user'), isNull);
    await db.close();
    await folder.delete(recursive: true);
  });

  test('crash after server commit: journal resumes enrollment without key loss',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final crypto = CryptoService();
    final kp = await RSA.generate(4096);
    final root = await publicSpki(kp.publicKey);
    final folder = await Directory.systemTemp.createTemp('shade-v2-crash-');
    final db = await DatabaseService.openForTest(
        databaseFactoryFfi, '${folder.path}/db');
    final store = V2Store(db);

    final process = await Process.start(
        'node', ['../server/tools/alpha-native-transport.mjs']);
    final lines = StreamIterator(process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter()));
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
    const phrase = 'synthetic crash recovery phrase only';

    final crashTransport =
        _CrashAfterCommitTransport(init['origin'] as String, crypto);
    crashTransport.sessionCookie = init['nativeCookie'] as String;
    addTearDown(crashTransport.dispose);
    final repo = V2ChatRepository(
        transport: crashTransport,
        crypto: crypto,
        store: store,
        account: 'native_android',
        root: root,
        privateKey: kp.privateKey);
    await repo.load();

    // Сбой после коммита: сервер enrolled, локально аккаунта нет, журнал есть.
    await expectLater(
        repo.enrollLegacy(recoveryPassphrase: phrase),
        throwsA(isA<AlphaTransportException>()));
    expect(crashTransport.crashed, true);
    expect(repo.enrolled, false);
    final journal = await store.loadEnrollmentJournal('native_android');
    expect(journal, isNotNull);
    expect(journal!['phase'], 'prepared');
    final journaledGenesis =
        Map<String, dynamic>.from(journal['genesis'] as Map);

    // «Перезапуск»: новый транспорт/репозиторий, то же хранилище и ключ.
    final transport = AlphaTransport(init['origin'] as String, crypto);
    transport.sessionCookie = init['nativeCookie'] as String;
    addTearDown(transport.dispose);
    final resumed = V2ChatRepository(
        transport: transport,
        crypto: crypto,
        store: store,
        account: 'native_android',
        root: root,
        privateKey: kp.privateKey);
    await resumed.load();

    // Неверная фраза не повреждает журнал и не создаёт новый genesis.
    await expectLater(
        resumed.enrollLegacy(recoveryPassphrase: 'wrong passphrase wrong passphrase'),
        throwsA(predicate((e) => e.toString().contains('Recovery-фраза'))));
    expect(await store.loadEnrollmentJournal('native_android'), isNotNull);
    expect(resumed.enrolled, false);

    // Верная фраза: каталог перенимается, recovery разблокируется, журнал удалён.
    final result = await resumed.enrollLegacy(recoveryPassphrase: phrase);
    expect(result['revision'], 1);
    expect(result['adopted'], true);
    expect(resumed.enrolled, true);
    expect(await store.loadEnrollmentJournal('native_android'), isNull);
    final acc = await store.loadAccount('native_android');
    expect(sha256Hex(genesisText(acc!['genesis'] as Map<String, dynamic>)),
        sha256Hex(genesisText(journaledGenesis)));
    final v2 = DeviceV2Crypto(crypto);
    final pem = await v2.unlockRecoveryBackup(
        acc['recovery'] as Map<String, dynamic>,
        phrase,
        acc['genesis'] as Map<String, dynamic>);
    expect(pem, contains('BEGIN PRIVATE KEY'));

    // Повторный enroll не дублирует каталог (идемпотентный resume).
    final again = await resumed.enrollLegacy(recoveryPassphrase: phrase);
    expect(again['revision'], 1);
    expect((await store.loadAccount('native_android'))!['history'] as List,
        hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 6)));
}