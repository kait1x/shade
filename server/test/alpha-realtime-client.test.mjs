import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { randomBytes } from 'node:crypto';
import { setTimeout as pause } from 'node:timers/promises';
import { io } from 'socket.io-client';

import { fixture, identity, operation, proof, register, trust } from './helpers/alpha-fixture.mjs';
import { openMessage, sealMessage } from '../../client/web/device_crypto.mjs';

async function waitFor(condition, label) {
  const end = Date.now() + 12000;
  while (!condition() && Date.now() < end) await pause(25);
  assert.ok(condition(), label);
}

test('web resumes realtime after proof failure, radio loss, server disconnect and page restore', { timeout: 90000 }, async t => {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'shade-realtime-'));
  const f = await fixture({ dataDir, storageSecret: randomBytes(32).toString('hex') });
  f.io.engine.opts.pingInterval = 1200;
  f.io.engine.opts.pingTimeout = 800;
  const [alice, bob] = await Promise.all(['alice_realtime', 'bob_realtime'].map(identity));
  let cookie = await f.login('synthetic-alice-realtime');
  const bc = await f.login('synthetic-bob-realtime');
  await register(f, alice, cookie);
  await register(f, bob, bc);

  async function send(text) {
    const message = await sealMessage(text, [bob.manifest], [alice.manifest], bob.session, trust(bob, alice));
    assert.equal((await operation(f, bob, bc, 'send', message)).result.accepted, true);
  }
  await send('Establishes the relationship');
  const peer = io(f.origin, { forceNew: true, autoConnect: false, transports: ['websocket'],
    extraHeaders: { Cookie: bc }, auth: await proof(f, bob, bc, 'socket') });
  t.after(async () => { peer.disconnect(); await f.close(); await fs.rm(dataDir, { recursive: true, force: true }); });
  await new Promise((resolve, reject) => {
    peer.once('connect', resolve);
    peer.once('connect_error', reject);
    peer.connect();
  });

  const win = new EventTarget();
  const doc = Object.assign(new EventTarget(), { hidden: false });
  const network = { onLine: true };
  const fetchHttp = globalThis.fetch;
  let proofFailed = false;
  let renewals = 0;
  Object.defineProperties(globalThis, {
    window: { configurable: true, value: win },
    document: { configurable: true, value: doc },
    navigator: { configurable: true, value: network },
  });
  const { AlphaClient } = await import('../../client/web/alpha-client.mjs');
  const client = new AlphaClient();
  client.session = alice.session;
  client.state = { registered: true };
  client.refreshOwn = async () => {};
  let syncs = 0;
  client.sync = async () => { syncs++; };
  win.io = options => {
    const socket = io(f.origin, { ...options, forceNew: true, extraHeaders: {} });
    const connect = socket.connect.bind(socket);
    socket.connect = () => {
      socket.io.opts.extraHeaders.Cookie = cookie;
      return connect();
    };
    return socket;
  };
  const actualProof = client.proof.bind(client);
  client.proof = async (...args) => {
    if (args[0] === 'socket' && !proofFailed) {
      proofFailed = true;
      throw new TypeError('Network route unavailable');
    }
    return actualProof(...args);
  };
  globalThis.fetch = async (input, options) => {
    if (typeof input !== 'string' || !input.startsWith('/')) return fetchHttp(input, options);
    const response = await fetchHttp(f.origin + input, { ...options,
      headers: { ...options.headers, Cookie: cookie, Origin: f.origin } });
    if (input === '/api/v2/session/device' && response.ok) {
      renewals++;
      cookie = response.headers.getSetCookie().at(-1).split(';')[0];
    }
    return response;
  };
  t.after(() => { client.stop(); globalThis.fetch = fetchHttp; });

  const aliceSockets = () => [...f.io.sockets.sockets.values()].filter(s => s.data.account === alice.session.account);
  let watches = 0;
  f.io.on('connection', socket => {
    if (socket.data.account === alice.session.account) socket.on('watch', () => watches++);
  });
  const isOnline = () => client.presence[bob.session.account]?.online === true;
  client.watchPeer(bob.session.account, true);
  await client.start();
  await waitFor(isOnline, 'subscription queued before start must be sent after proof retry');
  client.watchPeer(bob.session.account, true);
  assert.equal(watches, 1);

  aliceSockets()[0].conn.transport.send = () => {};
  await waitFor(() => !client.connected, 'missing heartbeat must close the client connection');
  assert.equal(isOnline(), false);
  await send('sent while realtime was disconnected');
  await waitFor(isOnline, 'watch must be restored after missing heartbeat');
  assert.equal(watches, 2);
  assert.equal(aliceSockets().length, 1);

  const stillSignedIn = cookie;
  assert.equal((await f.request('/api/logout', {}, stillSignedIn)).response.status, 200);
  await waitFor(() => renewals === 1 && isOnline(), 'relay disconnect and expired cookie must recover');
  assert.equal(watches, 3);
  assert.equal(aliceSockets().length, 1);
  peer.emit('typing', { peer: alice.session.account });
  await waitFor(() => client.typingUntil[bob.session.account] > Date.now(), 'typing must resume');

  const messages = await client.operation('fetch');
  assert.equal(messages.length, 2);
  assert.equal(await openMessage(messages.at(-1), alice.session, trust(bob, alice)), 'sent while realtime was disconnected');
  await client.operation('ack', messages.map(({message}) => [message.from, message.deviceId, message.id].join(':')));
  assert.deepEqual(await client.operation('fetch'), []);

  network.onLine = false;
  win.dispatchEvent(new Event('offline'));
  assert.equal(isOnline(), false);
  assert.deepEqual(client.typingUntil, {});
  network.onLine = true;
  win.dispatchEvent(new Event('online'));
  await waitFor(isOnline, 'online event must reconnect');
  doc.hidden = true;
  doc.dispatchEvent(new Event('visibilitychange'));
  assert.equal(watches, 4);
  doc.hidden = false;
  doc.dispatchEvent(new Event('visibilitychange'));
  await waitFor(() => isOnline() && watches === 5, 'foreground must reconnect');
  client.stop();
  await client.start();
  await waitFor(isOnline, 'page restore must preserve the open conversation watch');
  assert.equal(watches, 6);
  assert.equal(aliceSockets().length, 1);
  assert.ok(syncs >= 3);

  // Chat rows receive authorized typing without opening a presence watch.
  client.state.contacts = { [bob.session.account]: {} };
  client.watchPeer(bob.session.account, false);
  assert.equal(client.watching.has(bob.session.account), false);
  const oldExpiry = client.typingUntil[bob.session.account] || 0;
  // The relay throttles typing for the pair, including the earlier hint.
  await pause(2100);
  peer.emit('typing', { peer: alice.session.account });
  await waitFor(() => client.typingUntil[bob.session.account] > Math.max(oldExpiry, Date.now()),
    'a known chat must receive typing without a presence subscription');
  assert.equal(watches, 6);

});
