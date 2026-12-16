import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { randomBytes } from 'node:crypto';
import { IDBFactory } from 'fake-indexeddb';
import sharp from 'sharp';
import { fixture, identity, register } from './helpers/alpha-fixture.mjs';
import { readState } from '../../client/web/alpha-storage.mjs';

Object.defineProperties(globalThis, {
  window: { configurable: true, value: new EventTarget() },
  navigator: { configurable: true, value: { onLine: true } }
});
const { AlphaClient } = await import('../../client/web/alpha-client.mjs');

test('PWA → signed v2 avatar routes → fresh owner and peer preserve each frame', async t => {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'shade-frames-'));
  const server = await fixture({ dataDir, storageSecret: randomBytes(32).toString('hex') });
  const fetchHttp = globalThis.fetch;
  t.after(async () => {
    globalThis.fetch = fetchHttp;
    await server.close();
    await fs.rm(dataDir, { recursive: true, force: true });
  });
  const [a, b] = await Promise.all(['frame_alice', 'frame_bob'].map(identity));
  const ac = await server.login('synthetic-frame-alice'), bc = await server.login('synthetic-frame-bob');
  await register(server, a, ac);
  await register(server, b, bc);
  let cookie = ac;
  globalThis.fetch = (url, opts) => {
    assert.ok(url.startsWith('/api/v2/'));
    return fetchHttp(server.origin + url, { ...opts, headers: { ...opts.headers, Cookie: cookie, Origin: server.origin } });
  };
  globalThis.indexedDB = new IDBFactory();
  function freshClient(who, revision = 0) {
    const client = new AlphaClient();
    client.session = who.session;
    client.revision = revision;
    client.state = { registered: true, messages: [] };
    return client;
  }
  let alice = freshClient(a);
  assert.equal((await alice.loadProfile()).avatarFrame, 'none');
  const avatar = (await sharp(randomBytes(160 * 160 * 3), {
    raw: { width: 160, height: 160, channels: 3 }
  }).png().toBuffer()).toString('base64');
  assert.ok(avatar.length > 65536, 'requires multiple upload parts');
  const frames = ['minimal', 'silver', 'graphite', 'mercuryFang', 'lockCircuit', 'spectralOrbit', 'razorRelay', 'none'];
  for (const [index, direct] of frames.entries()) {
    // Change the frame again with the photo so a stale fallback cannot pass.
    const frame = frames.at(index - 1);
    assert.equal((await alice.saveProfile({ frame: direct })).avatarFrame, direct, 'frame only: ' + direct);
    assert.equal((await alice.saveProfile({ avatar, frame })).avatarFrame, frame, 'chunk upload: ' + frame);
    const saved = await readState(alice.session);
    assert.equal(saved.value.profile.avatarFrame, frame);
    cookie = bc;
    const peer = await freshClient(b).peerAvatar(a.session.account);
    assert.equal(peer.frame, frame);
    assert.ok(peer.image);
    cookie = ac;
    alice = freshClient(a, saved.revision);
    assert.equal((await alice.loadProfile()).avatarFrame, frame);
  }
  const removed = await alice.saveProfile({ avatar: null });
  assert.equal(removed.avatarImage, null);
  assert.equal(removed.avatarFrame, 'razorRelay', 'no frame change requested');
  await assert.rejects(alice.saveProfile({ frame: 'razorrelay', displayName: 'No partial save' }), /рамка/);
  const unchanged = await alice.loadProfile();
  assert.equal(unchanged.avatarRevision, removed.avatarRevision);
  assert.equal(unchanged.displayName, removed.displayName);
});
