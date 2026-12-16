// IndexedDB storage reliability logic (node + fake-indexeddb): vault commit
// flush isolation, state CAS revisions, and v1→v2 additive upgrade. The real
// WebKit kill/flush behaviour is additionally covered by browser QA reloads.
import test from 'node:test';
import { beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import 'fake-indexeddb/auto';
import { IDBFactory } from 'fake-indexeddb';
import { createVault, unlockVault, saveVault, loadVault, listVaults, unlockRecoveryBackup } from '../../client/web/device_crypto.mjs';
import { createDeviceRegistry } from '../multidevice/registry.mjs';
import { identity } from './helpers/alpha-fixture.mjs';
import { readReadMarks, readState, saveReadMarks, writeState } from '../../client/web/alpha-storage.mjs';

const phrase = 'synthetic storage reliability passphrase';
// Fresh IndexedDB factory per test: databases never leak between scenarios.
beforeEach(() => {
  globalThis.indexedDB = new IDBFactory();
  // Minimal synchronous localStorage shim (WebKit-durable journal path).
  const store = new Map();
  globalThis.localStorage = {
    getItem: k => (store.has(k) ? store.get(k) : null),
    setItem: (k, v) => { store.set(k, String(v)); },
    removeItem: k => { store.delete(k); }
  };
});

test('vault save flushes durably, keeps meta out of listings, rejects duplicates', async () => {
  const vault = await createVault('storage_test', phrase);
  await saveVault(vault);
  const loaded = await loadVault(vault.id);
  assert.equal(loaded.id, vault.id);
  assert.equal(loaded.ciphertext, vault.ciphertext);
  const all = await listVaults();
  assert.equal(all.length, 1); // the durability flush record lives in 'meta'
  assert.equal(all[0].id, vault.id);
  await assert.rejects(() => saveVault(vault), /already exists/);
  const session = await unlockVault(loaded, phrase);
  assert.equal(session.account, 'storage_test');
});

test('state writes are CAS-protected, verified by read-back and reversible', async () => {
  const vault = await createVault('state_test', phrase);
  const session = await unlockVault(vault, phrase);
  const empty = await readState(session);
  assert.equal(empty.revision, 0);
  assert.equal(empty.value, null);
  const value = { messages: [{ ref: 'a:b:c', text: 'привет' }], outbox: [] };
  assert.equal(await writeState(session, value, 0), 1);
  const read = await readState(session);
  assert.equal(read.revision, 1);
  assert.deepEqual(read.value, value);
  // Stale revision (another tab) must abort, not overwrite.
  await assert.rejects(() => writeState(session, { messages: [] }, 0), /другой вкладке/);
  assert.equal((await readState(session)).revision, 1);
  assert.equal(await writeState(session, { messages: [], outbox: [] }, 1), 2);
  assert.deepEqual((await readState(session)).value, { messages: [], outbox: [] });
});

test('read marks survive unlocking the vault again and merge concurrent tabs', async () => {
  const vault = await createVault('reads_test', phrase);
  const original = await unlockVault(vault, phrase);
  const history = { messages: [{ ref: 'a:b:c' }], outbox: [] };
  const revision = await writeState(original, history, 0);
  await Promise.all([
    saveReadMarks(original, { alice: 100 }),
    saveReadMarks(original, { alice: 200, bob: 300 }),
  ]);
  await saveReadMarks(original, { alice: 150 });

  const reopened = await unlockVault(vault, phrase);
  assert.deepEqual(await readReadMarks(reopened), { alice: 200, bob: 300 });
  assert.deepEqual(await readState(reopened), { revision, value: history });
  const otherVault = await createVault('other_reads_test', phrase);
  assert.deepEqual(await readReadMarks(await unlockVault(otherVault, phrase)), {});
});

test('deletion journal survives a rolled-back state commit (WebKit loss model)', async () => {
  const vault = await createVault('journal_test', phrase);
  const session = await unlockVault(vault, phrase);
  const m1 = { ref: 'a:primary:11', text: 'keep' };
  const m2 = { ref: 'a:primary:22', text: 'delete me' };
  await writeState(session, { messages: [m1, m2], outbox: [] }, 0);
  await writeState(session, { messages: [m1], outbox: [] }, 1);
  assert.deepEqual((await readState(session)).value.messages, [m1]);
  // Simulate the platform losing the final state commit: roll the raw record
  // back to the pre-delete snapshot. The journal must still hide the message.
  const db = await new Promise((resolve, reject) => {
    const req = indexedDB.open('shade-alpha-state');
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(Error('open failed'));
  });
  const stale = await new Promise((resolve, reject) => {
    const tx = db.transaction('states', 'readonly');
    const rq = tx.objectStore('states').get(session.id);
    tx.oncomplete = () => resolve(rq.result);
    tx.onabort = () => reject(Error('read failed'));
  });
  assert.equal(stale.revision, 2);
  // Forge a revision-2 record containing the deleted message (worst case:
  // the delete commit vanished but an older snapshot with the same revision
  // resurfaces). Journal entries are independent of the state record.
  const { encryptRecord } = await import('../../client/web/device_crypto.mjs');
  const forged = await encryptRecord(session, 'state', { messages: [m1, m2], outbox: [] });
  await new Promise((resolve, reject) => {
    const tx = db.transaction('states', 'readwrite');
    tx.objectStore('states').put({ id: session.id, revision: 2, encrypted: forged });
    tx.oncomplete = resolve;
    tx.onabort = () => reject(Error('forge failed'));
  });
  db.close();
  const recovered = await readState(session);
  assert.deepEqual(recovered.value.messages, [m1], 'journal must prevent resurrection');
});

test('synchronous localStorage journal survives total IDB batch loss (WebKit kill model)', async () => {
  const vault = await createVault('sync_journal', phrase);
  const session = await unlockVault(vault, phrase);
  const m1 = { ref: 'a:primary:11', text: 'keep' };
  const m2 = { ref: 'a:primary:22', text: 'delete me' };
  await writeState(session, { messages: [m1, m2], outbox: [] }, 0);
  await writeState(session, { messages: [m1], outbox: [] }, 1);
  // The durable journal must already contain the removal BEFORE any flush.
  const journal = JSON.parse(localStorage.getItem(`shade-alpha-deletions:${session.id}`));
  assert.ok(journal.entries.some(e => e.ref === 'a:primary:22'));
  // Worst case: the entire last IDB batch (state + IDB journal) is lost and an
  // older snapshot resurfaces. The localStorage journal still hides the ref.
  const db = await new Promise((resolve, reject) => {
    const req = indexedDB.open('shade-alpha-state');
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(Error('open failed'));
  });
  const { encryptRecord } = await import('../../client/web/device_crypto.mjs');
  const forged = await encryptRecord(session, 'state', { messages: [m1, m2], outbox: [] });
  await new Promise((resolve, reject) => {
    const tx = db.transaction(['states', 'deletions'], 'readwrite');
    tx.objectStore('states').put({ id: session.id, revision: 2, encrypted: forged });
    tx.objectStore('deletions').clear();
    tx.oncomplete = resolve;
    tx.onabort = () => reject(Error('forge failed'));
  });
  db.close();
  const recovered = await readState(session);
  assert.deepEqual(recovered.value.messages, [m1], 'sync journal must survive IDB loss');
});

test('refreshDurability re-commits without changing revision (pagehide flush)', async () => {
  const { refreshDurability } = await import('../../client/web/alpha-storage.mjs');
  const vault = await createVault('refresh_test', phrase);
  const session = await unlockVault(vault, phrase);
  const value = { messages: [{ ref: 'a:primary:11', text: 'keep' }], outbox: [] };
  const revision = await writeState(session, value, 0);
  assert.equal(revision, 1);
  await refreshDurability(session, value, revision);
  const after = await readState(session);
  assert.equal(after.revision, 1, 'refresh must not bump the revision');
  assert.deepEqual(after.value.messages, value.messages);
  // Journal re-warm uses a varying tick so StorageTracker schedules a sync.
  const journal = JSON.parse(localStorage.getItem(`shade-alpha-deletions:${session.id}`) || '{"tick":-1}');
  assert.ok(journal.tick >= 0);
  // No-op guards: missing session/value/revision never throw.
  await refreshDurability(null, value, 1);
  await refreshDurability(session, null, 1);
  await refreshDurability(session, value, 0);
});

test('a stale tab hiding at revision 4 cannot roll back a queued Saved Message at 5', async t => {
  globalThis.window = new EventTarget();
  Object.defineProperty(navigator, 'onLine', { value: false, configurable: true });
  t.after(() => { delete globalThis.window; delete navigator.onLine; });
  const { AlphaClient } = await import('../../client/web/alpha-client.mjs');
  const { refreshDurability } = await import('../../client/web/alpha-storage.mjs');
  const { vault, session, genesis, manifest } = await identity('saved_tabs');
  const current = new AlphaClient();
  current.session = session;
  current.revision = 0;
  const initial = { own: { root: vault.signingKey, genesis, history: [manifest] },
    contacts: {}, messages: [], outbox: [], pendingAck: [], registered: true };
  for (let i = 0; i < 4; i++) await current.save(initial);
  const stale = await readState(session);
  assert.equal(stale.revision, 4);
  const id = await current.send(session.account, 'Избранное без сети');
  assert.equal(current.revision, 5);
  assert.equal(current.state.outbox[0].id, id);

  // The pagehide / visibilitychange path is fire-and-forget in the UI.
  await refreshDurability(session, stale.value, stale.revision);
  const reopened = await readState(session);
  assert.equal(reopened.revision, 5);
  assert.equal(reopened.value.messages[0].text, 'Избранное без сети');
  assert.deepEqual(reopened.value.outbox, current.state.outbox, 'retain the original signed envelope');
  // Normal writes by a stale tab must still signal a conflict, not overwrite or auto-merge.
  await assert.rejects(() => writeState(session, stale.value, stale.revision), /другой вкладке/);
  assert.equal(await writeState(session, reopened.value, reopened.revision), 6);
});

test('a pagehide flush never substitutes in-memory edits even at the current revision', async () => {
  const { refreshDurability } = await import('../../client/web/alpha-storage.mjs');
  const session = { id: 'tab', account: 'saved_tabs', storage: await crypto.subtle.generateKey(
    { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']) };
  const saved = { messages: [{ ref: 'a:b:c', text: 'keep' }], outbox: [{ id: 'c' }] };
  await writeState(session, saved, 0);
  await refreshDurability(session, { messages: [], outbox: [] }, 1);
  assert.deepEqual(await readState(session), { revision: 1, value: saved });
});

test('a losing cross-tab delete cannot journal a removal before the CAS check', async t => {
  const session = { id: 'journal', account: 'saved_tabs', storage: await crypto.subtle.generateKey(
    { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']) };
  const saved = { messages: [{ ref: 'a:b:c', text: 'keep' }], outbox: [] };
  await writeState(session, saved, 0);
  // Another tab commits between the delete's initial read and its write transaction.
  const decrypt = crypto.subtle.decrypt.bind(crypto.subtle);
  t.mock.method(crypto.subtle, 'decrypt', async (...args) => {
    await writeState(session, saved, 1);
    return decrypt(...args);
  }, { times: 1 });
  await assert.rejects(() => writeState(session, { messages: [], outbox: [] }, 1), /другой вкладке/);
  assert.deepEqual(await readState(session), { revision: 2, value: saved });
});

test('v1 databases upgrade additively to v2 without losing vaults', async () => {
  // Simulate a pre-existing version-1 database with a stored vault record.
  const vault = await createVault('upgrade_test', phrase);
  await new Promise((resolve, reject) => {
    const req = indexedDB.open('shade-device-v2', 1);
    req.onupgradeneeded = () => req.result.createObjectStore('vaults', { keyPath: 'id' });
    req.onsuccess = () => {
      const db = req.result;
      const tx = db.transaction('vaults', 'readwrite');
      tx.objectStore('vaults').put(vault);
      tx.oncomplete = () => { db.close(); resolve(); };
      tx.onabort = () => reject(Error('setup failed'));
    };
    req.onerror = () => reject(Error('setup open failed'));
  });
  const loaded = await loadVault(vault.id); // opens v2, runs additive upgrade
  assert.equal(loaded.ciphertext, vault.ciphertext);
  const session = await unlockVault(loaded, phrase);
  assert.equal(session.account, 'upgrade_test');
  // The upgraded database accepts the durability flush path.
  await saveVault(await createVault('upgrade_second', phrase));
  assert.equal((await listVaults()).length, 2);
});
for (const replacePendingRecovery of [false, true]) {
  test(`web registration preserves local keys when ${replacePendingRecovery ? 'replacing' : 'reopening'} the pending backup`, async t => {
    globalThis.window = new EventTarget();
    t.after(() => { delete globalThis.window; });
    Object.defineProperty(navigator, 'onLine', { value: true, configurable: true });
    t.after(() => { delete navigator.onLine; });
    const { AlphaClient } = await import('../../client/web/alpha-client.mjs');
    const recoveryPassword = 'synthetic recovery password';
    let serverTime = Date.now() + 10 * 60_000;
    const registry = await createDeviceRegistry({
      users: new Map(), persist: async () => {},
      verifyGoogle: async () => ({ googleSub: 'synthetic-registration' }),
      clock: () => serverTime,
    });
    t.mock.method(globalThis, 'fetch', async (route, request) => {
      if (route === '/api/session') {
        return Response.json({ authenticated: true, account: null, serverTime });
      }
      assert.equal(route, '/api/v2/register');
      await registry.register(JSON.parse(request.body));
      return Response.json({ ok: true });
    });
    const client = new AlphaClient();
    await client.prepare('resume_test', phrase, recoveryPassword);
    const original = client.state.own.genesis;
    assert.equal(original.createdAt, serverTime);

    serverTime += 6 * 60_000;
    await assert.rejects(client.register(), /stale_registration/);
    await assert.rejects(client.register({ recoveryPassword: 'wrong password' }), /registration_password_invalid/);
    assert.equal(client.state.own.genesis, original);
    const finalPassword = replacePendingRecovery ? 'a new synthetic recovery password' : recoveryPassword;
    await client.register({ recoveryPassword: finalPassword, replacePendingRecovery });

    const registered = registry.directory('resume_test');
    assert.equal(registered.genesis.createdAt, serverTime);
    assert.deepEqual(registered.genesis.firstDevice, original.firstDevice);
    assert.equal(registered.history[0].issuedAt, serverTime);
    assert.equal(registered.genesis.recoveryKey === original.recoveryKey, !replacePendingRecovery);
    assert.ok(await unlockRecoveryBackup(client.state.backup, finalPassword, registered.genesis));
    assert.equal((await readState(client.session)).value.registered, true);
    await assert.rejects(client.register({ recoveryPassword, replacePendingRecovery: true }), /Регистрация уже завершена/);
  });
}

test('a web photo commits every signed chunk together before sending', async t => {
  globalThis.window = new EventTarget();
  Object.defineProperty(navigator, 'onLine', { value: false, configurable: true });
  t.after(() => { delete globalThis.window; delete navigator.onLine; });
  const { AlphaClient, ref } = await import('../../client/web/alpha-client.mjs');
  const client = new AlphaClient();
  const { session, genesis, manifest } = await identity('photo_test');
  client.session = session;
  client.state = { own: { root: genesis.firstDevice.signingKey, genesis, history: [manifest] },
    outbox: [], messages: [] };
  let saves = 0;
  client.save = async next => { saves++; client.state = next; };
  client.operation = async () => assert.fail('Offline photo attempted to use the network');
  const source = Buffer.alloc(70 * 1024, 123).toString('base64');
  await client.sendMedia(session.account, source);
  assert.equal(saves, 1);
  assert.equal(client.state.outbox.length, 3);
  assert.equal(client.state.messages[0].status, 'queued');
  assert.equal(client.state.messages[0].media.data, source);
  assert.deepEqual(client.state.messages[0].chunkRefs, client.state.outbox.map(ref));
});

test('a full device queue backs off that peer and keeps other sends working', async t => {
  globalThis.window = new EventTarget();
  t.after(() => { delete globalThis.window; });
  const { AlphaClient } = await import('../../client/web/alpha-client.mjs');
  const client = new AlphaClient();
  const one = { from: 'alice', to: 'bob', deviceId: 'primary', id: 'one' };
  const two = { ...one, id: 'two' };
  const three = { ...one, id: 'three', to: 'carol' };
  client.state = { outbox: [one, two, three],
    messages: [one, two, three].map(m => ({ ref: `${m.from}:${m.deviceId}:${m.id}` })) };
  client.save = async next => { client.state = next; };
  client.scheduleSync = () => {};
  const attempted = [];
  let full = true;
  client.operation = async (_, message) => {
    attempted.push(message.id);
    if (full && message.to === 'bob') throw Error('device_queue_full');
  };
  await assert.rejects(client.flush(), /device_queue_full/);
  await client.flush();
  assert.deepEqual(attempted, ['one', 'three']);
  assert.deepEqual(client.state.outbox, [one, two]);
  full = false;
  client.queueRetryAt.set('bob', 0);
  await client.flush();
  assert.deepEqual(attempted, ['one', 'three', 'one', 'two']);
  assert.deepEqual(client.state.outbox, []);
});

test('web status refresh retains confirmed reads after reopening the vault', async t => {
  globalThis.window = new EventTarget();
  t.after(() => { delete globalThis.window; });
  const { AlphaClient } = await import('../../client/web/alpha-client.mjs');
  const vault = await createVault('sender_test', phrase);
  const session = await unlockVault(vault, phrase);
  const device = { account: 'receiver', id: 'primary', acknowledgedAt: 100, readAt: 200 };
  const messages = [
    { ref: 'text', from: session.account, status: 'accepted', devices: [device] },
    { ref: 'photo', from: session.account, status: 'accepted', chunkRefs: ['chunk'], devices: [device] },
  ];
  await writeState(session, { messages, pendingAck: [], registered: true }, 0);
  const client = new AlphaClient();
  await client.load(vault, phrase);
  client.operation = async (op, refs) => {
    assert.equal(op, 'status');
    assert.deepEqual(refs, ['chunk']);
    return { chunk: [{ account: device.account, id: device.id, acknowledgedAt: 150 }] };
  };
  await client.refreshDelivery();

  const reopened = await readState(session);
  assert.deepEqual(reopened.value.messages[0].devices, [device]);
  assert.deepEqual(reopened.value.messages[1].devices, [{ ...device, acknowledgedAt: 150 }]);
  await client.refreshDelivery();
  assert.equal((await readState(session)).revision, reopened.revision);
  assert.equal(client.revision, reopened.revision);

  const online = Object.getOwnPropertyDescriptor(navigator, 'onLine');
  Object.defineProperty(navigator, 'onLine', { value: true, configurable: true });
  t.after(() => {
    if (online) Object.defineProperty(navigator, 'onLine', online);
    else delete navigator.onLine;
  });
  client.refreshOwn = async () => {};
  client.flush = async () => {};
  const status = client.operation;
  client.operation = async (op, body) => {
    if (op === 'fetch') return [];
    if (op === 'retractions') return { retractions: [] };
    return status(op, body);
  };
  await client.sync();
  assert.equal(client.revision, reopened.revision);
});


test('web send uses the relay clock and adopts a concurrent directory renewal', async t => {
  globalThis.window = new EventTarget();
  Object.defineProperty(navigator, 'onLine', { value: true, configurable: true });
  t.after(() => { delete globalThis.window; delete navigator.onLine; });
  const { AlphaClient } = await import('../../client/web/alpha-client.mjs');
  const { approveDevices, createGenesis, openMessage } = await import('../../client/web/device_crypto.mjs');
  const { verifyMessage } = await import('../../client/web/protocol/device-v2.mjs');
  const device = await identity('clock_send');
  const relayTime = Date.now();
  const issuedAt = relayTime - 23.5 * 3600000;
  const genesis = await createGenesis(device.vault, device.session, device.genesis.recoveryKey, issuedAt);
  const old = await approveDevices(genesis, [], device.manifest.devices, device.session, null, issuedAt);
  const renewed = await approveDevices(genesis, [old], old.devices, device.session, null, relayTime);
  const directory = history => ({ root: device.vault.signingKey, genesis, history });
  const client = new AlphaClient();
  client.session = device.session;
  client.state = { registered: true, own: directory([old]), contacts: {}, messages: [], outbox: [] };
  client.save = async next => { client.state = next; };
  client.scheduleSync = () => {};
  let reads = 0, installs = 0;
  t.mock.method(globalThis, 'fetch', async route => {
    assert.equal(route, '/api/session');
    const history = ++reads === 1 ? [old] : [old, renewed];
    return Response.json({ authenticated: true, account: 'clock_send', serverTime: relayTime,
      directory: directory(history) });
  });
  client.operation = async op => {
    assert.equal(op, 'install');
    installs++;
    throw Error('stale_directory');
  };
  const realNow = Date.now;
  t.mock.method(Date, 'now', () => realNow() + 5 * 60000);
  await client.send('clock_send', 'Сообщение при расхождении часов');
  assert.equal(installs, 1, 'a fresh roster removes the need to renew again');
  assert.equal(reads, 2);
  assert.deepEqual(client.state.own.history, [old, renewed]);
  const m = client.state.outbox[0];
  assert.ok(m.createdAt >= relayTime && m.createdAt < relayTime + 30000);
  await verifyMessage(m, renewed, renewed, relayTime);
  const bundle = { message: m, senderHistory: [old, renewed], recipientHistory: [old, renewed] };
  assert.equal(await openMessage(bundle, device.session, client.trust('clock_send', 'clock_send'), relayTime),
    'Сообщение при расхождении часов');
});
