import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { randomBytes } from 'node:crypto';
import { IDBFactory } from 'fake-indexeddb';
import { fixture, identity, register } from './helpers/alpha-fixture.mjs';
import { readState } from '../../client/web/alpha-storage.mjs';

const network = { onLine: false };
Object.defineProperties(globalThis, {
  window: { configurable: true, value: new EventTarget() },
  navigator: { configurable: true, value: network }
});
const { AlphaClient, ref } = await import('../../client/web/alpha-client.mjs');
const mediaRef = 'media:' + 'c'.repeat(32);
const parts = ['1', '2'].map(n => ({ from: 'alice', deviceId: 'primary', id: n.repeat(64) }));
const text = { from: 'alice', deviceId: 'primary', id: '3'.repeat(64) };
const media = { ref: mediaRef, from: 'alice', chunkRefs: parts.map(ref), status: 'queued' };

async function localClient() {
  globalThis.indexedDB = new IDBFactory();
  network.onLine = false;
  const client = new AlphaClient();
  client.session = { account: 'alice', id: 'primary',
    storage: await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']) };
  client.revision = 0;
  await client.save({ registered: true, messages: [media, { ref: ref(text), from: 'alice' }],
    outbox: [...parts, text], pendingAck: [], retractionSince: 7 });
  return client;
}

test('deleteLocal cancels every queued media envelope offline, not an unrelated send', async () => {
  const client = await localClient();
  await client.deleteLocal(mediaRef);
  const { value } = await readState(client.session);
  assert.deepEqual(value.messages.map(m => m.ref), [ref(text)]);
  assert.deepEqual(value.outbox.map(ref), [ref(text)]);
  client.state = value;
  const sent = [];
  client.operation = async (op, message) => { sent.push([op, message.id]); };
  await client.flush();
  assert.deepEqual(sent, [['send', text.id]]);
});

test('a stale snapshot plus the deletion journal cannot resurrect queued media parts', async t => {
  const client = await localClient();
  const entry = { ref: mediaRef, at: Date.now() };
  globalThis.localStorage = { getItem: () => JSON.stringify([entry]) };
  t.after(() => { delete globalThis.localStorage; });
  const { value } = await readState(client.session);
  assert.deepEqual(value.messages.map(m => m.ref), [ref(text)]);
  assert.deepEqual(value.outbox.map(ref), [ref(text)]);
});

test('local media deletion ACKs only pending parts and cannot commit after an ACK error', async () => {
  const client = await localClient();
  await client.save({ ...client.state, messages: [{ ...media, from: 'bob', status: 'received' }],
    outbox: [], pendingAck: [ref(parts[1]), ref(text)] });
  client.operation = async () => { throw Error('offline'); };
  await assert.rejects(client.deleteLocal(mediaRef), /offline/);
  assert.equal((await readState(client.session)).value.messages.length, 1);
  const calls = [];
  client.operation = async (op, refs) => { calls.push([op, refs]); };
  await client.deleteLocal(mediaRef);
  assert.deepEqual(calls, [['ack', [ref(parts[1])]]]);
  assert.deepEqual(client.state.pendingAck, [ref(text)]);
});

test('own retraction cannot skip unseen peer tombstones by jumping to the wall clock', async () => {
  const client = await localClient();
  const peerRef = 'bob:primary:' + 'a'.repeat(64);
  await client.save({ ...client.state, outbox: [],
    messages: [{ ref: ref(text), from: 'alice' }, { ref: peerRef, from: 'bob' }] });
  client.refreshOwn = async () => {};
  client.operation = async (op, body) => {
    if (op === 'retract') return { retracted: 1 };
    if (op === 'fetch') return [];
    assert.equal(op, 'retractions');
    return { retractions: body.since < 8 ? [{ ref: peerRef, deletedAt: 8 }] : [] };
  };
  await client.retract(ref(text));
  network.onLine = true;
  await client.sync();
  assert.deepEqual(client.state.messages, []);
  assert.equal(client.state.retractionSince, 8);
});

test('a chunk tombstone purges an incomplete incoming transfer before the cursor moves', async () => {
  const client = await localClient();
  await client.save({ ...client.state, outbox: [], messages: [],
    parts: { partial: { chunks: { 0: 'QQ==' }, chunkRefs: { 0: ref(parts[0]) } },
      untouched: { chunks: { 0: 'Qg==' }, chunkRefs: { 0: ref(text) } } } });
  client.refreshOwn = async () => {};
  client.operation = async op => op === 'fetch' ? [] : { retractions: [{ ref: ref(parts[0]), deletedAt: 8 }] };
  network.onLine = true;
  await client.sync();
  const { value } = await readState(client.session);
  assert.deepEqual(Object.keys(value.parts), ['untouched']);
  assert.equal(value.retractionSince, 8);
});

test('PWA sendMedia → relay → recipient → retract removes a multi-part voice note on both devices', async t => {
  globalThis.indexedDB = new IDBFactory();
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'shade-delete-'));
  const server = await fixture({ dataDir: dir, storageSecret: randomBytes(32).toString('hex') });
  const originalFetch = globalThis.fetch;
  t.after(async () => {
    globalThis.fetch = originalFetch;
    await server.close();
    await fs.rm(dir, { recursive: true, force: true });
  });
  const [a, b] = await Promise.all(['del_alice', 'del_bob'].map(identity));
  const ac = await server.login('synthetic-del-alice'), bc = await server.login('synthetic-del-bob');
  await register(server, a, ac);
  await register(server, b, bc);
  let cookie = ac;
  globalThis.fetch = (url, opts) => {
    assert.ok(url.startsWith('/api/'));
    return originalFetch(server.origin + url, { ...opts, headers: { ...opts.headers, Cookie: cookie, Origin: server.origin } });
  };
  async function device(self, peer) {
    const client = new AlphaClient();
    client.session = self.session;
    client.revision = 0;
    const directory = who => client.verifyDirectory({
      genesis: who.genesis, history: [who.manifest], root: who.vault.signingKey
    }, null);
    await client.save({ registered: true, messages: [], outbox: [], pendingAck: [], own: await directory(self),
      contacts: { [peer.session.account]: await directory(peer) } });
    return client;
  }
  const alice = await device(a, b), bob = await device(b, a);
  network.onLine = false;
  const audio = randomBytes(40000).toString('base64');
  const id = await alice.sendMedia(b.session.account, audio, 'audio/mp4');
  const refs = alice.state.outbox.map(ref);
  assert.equal(refs.length, 2);
  const localId = await alice.send(b.session.account, 'local only');
  const sharedRef = ref(alice.state.outbox.find(m => m.id === localId));
  network.onLine = true;
  await alice.sync();
  cookie = bc;
  await bob.sync();
  assert.equal(bob.state.messages.find(m => m.media)?.media.data === audio, true);
  await assert.rejects(bob.retract('media:' + id), /отправитель/);
  cookie = ac;
  assert.ok(bob.state.messages.some(m => m.ref === sharedRef));
  await alice.deleteLocal(sharedRef);
  assert.ok((await readState(bob.session)).value.messages.some(m => m.ref === sharedRef),
    'a local delete cannot hide the recipient copy at the next unlock');
  await alice.retract('media:' + id);
  assert.equal(alice.state.messages.length, 0);
  cookie = bc;
  const tombstones = await bob.operation('retractions', { since: 0 });
  assert.deepEqual(tombstones.retractions.map(t => t.ref), refs);
  await bob.sync();
  assert.deepEqual(bob.state.messages.map(m => m.ref), [sharedRef]);
  assert.deepEqual((await readState(bob.session)).value.messages.map(m => m.ref), [sharedRef]);
});

test('deleteLocal cannot hide a shared message in another vault on the same browser', async () => {
  const alice = await localClient();
  const bob = new AlphaClient();
  bob.session = { account: 'bob', id: 'bob-device',
    storage: await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']) };
  bob.revision = 0;
  await bob.save({ messages: [{ ...media, status: 'received' }], pendingAck: [], outbox: [] });
  await alice.deleteLocal(mediaRef);
  assert.equal((await readState(alice.session)).value.messages.some(m => m.ref === mediaRef), false);
  assert.deepEqual((await readState(bob.session)).value.messages.map(m => m.ref), [mediaRef]);
});

test('legacy device-less tombstones still suppress stale rows until their normal expiry', async () => {
  const client = await localClient();
  const db = await new Promise((resolve, reject) => {
    const req = indexedDB.open('shade-alpha-state');
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
  try {
    await new Promise((resolve, reject) => {
      const tx = db.transaction('deletions', 'readwrite');
      const journal = tx.objectStore('deletions');
      journal.put({ ref: mediaRef, at: Date.now() });
      journal.put({ ref: ref(text), at: 1 });
      tx.oncomplete = resolve;
      tx.onabort = () => reject(tx.error);
    });
  } finally { db.close(); }
  const { value } = await readState(client.session);
  assert.deepEqual(value.messages.map(m => m.ref), [ref(text)]);
  assert.deepEqual(value.outbox.map(ref), [ref(text)]);
});
