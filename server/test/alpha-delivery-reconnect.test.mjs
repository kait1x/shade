import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import 'fake-indexeddb/auto';
import { fixture, identity, operation, register, trust } from './helpers/alpha-fixture.mjs';
import { openMessage } from '../../client/web/device_crypto.mjs';
import { readState } from '../../client/web/alpha-storage.mjs';

test('HTTP sync recovers a missing cookie and delivers the offline outbox without a socket', async t => {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'shade-http-reconnect-'));
  const f = await fixture({ dataDir, storageSecret: randomBytes(32).toString('hex') });
  t.after(async () => { await f.close(); await fs.rm(dataDir, { recursive: true, force: true }); });
  const [alice, bob] = await Promise.all(['alice_http', 'bob_http'].map(identity));
  const ac = await f.login('synthetic-alice'), bc = await f.login('synthetic-bob');
  await register(f, alice, ac);
  await register(f, bob, bc);

  globalThis.window = new EventTarget();
  Object.defineProperty(navigator, 'onLine', { value: false, configurable: true, writable: true });
  t.after(() => { delete globalThis.window; delete navigator.onLine; });
  const { AlphaClient } = await import('../../client/web/alpha-client.mjs');
  const client = new AlphaClient();
  client.session = alice.session;
  client.revision = 0;
  const pinned = device => client.verifyDirectory(f.registry.directory(device.session.account), null);
  client.state = { registered: true, own: await pinned(alice),
    contacts: { [bob.session.account]: await pinned(bob) },
    messages: [], outbox: [], pendingAck: [] };
  await client.send(bob.session.account, 'Отправлено без сети');
  const [queued] = (await readState(alice.session)).value.outbox;
  assert.ok(queued);

  // Only adapt browser-relative URLs and cookies. All challenge signatures,
  // directory checks, HTTP sends, decryption and ACKs use the real protocol.
  const http = globalThis.fetch;
  let cookie = bc, renewals = 0;
  t.mock.method(globalThis, 'fetch', async (route, options) => {
    if (!route.startsWith('/')) return http(route, options);
    const response = await http(f.origin + route, { ...options,
      headers: { ...options.headers, Cookie: cookie, Origin: f.origin } });
    if (route === '/api/v2/session/device') {
      renewals++;
      if (response.ok) cookie = response.headers.getSetCookie().at(-1).split(';')[0];
    }
    return response;
  });
  navigator.onLine = true;
  await assert.rejects(client.sync(), /google_login_required/, 'never replace a different account');
  assert.equal(renewals, 0);
  assert.deepEqual(client.state.outbox, [queued]);

  cookie = '';
  await client.sync();
  await client.sync();
  assert.equal(renewals, 1);
  assert.equal(client.lastError, '');
  const saved = (await readState(alice.session)).value;
  assert.deepEqual(saved.outbox, []);
  assert.equal(saved.messages.length, 1);
  assert.equal(saved.messages[0].status, 'accepted');
  const inbox = (await operation(f, bob, bc, 'fetch')).result;
  assert.equal(inbox.length, 1);
  assert.deepEqual(inbox[0].message, queued);
  assert.equal(await openMessage(inbox[0], bob.session, trust(alice, bob)), 'Отправлено без сети');
});
