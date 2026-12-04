import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { connectionDay, connectionsFor, recordConnection, migrateConnections } from '../multidevice/connections.mjs';
import { fixture, identity, operation, register, trust } from './helpers/alpha-fixture.mjs';
import { CONNECTION_MESSAGE_PREFIX } from '../../client/web/protocol/device-v2.mjs';
import { sealMessage } from '../../client/web/device_crypto.mjs';

test('mutual days advance once, missing days cool, and the record survives resuming', () => {
  const state = {};
  const view = (day, viewer = 'alice') => connectionsFor(state, viewer, day);
  const send = (day, from = 'alice', to = 'bobby') => recordConnection(state, from, to, day);
  send(1); send(1); send(1, 'alice', 'alice');
  assert.deepEqual(view(1), {});
  send(2, 'bobby', 'alice');
  assert.deepEqual(view(2), {});
  send(2);
  assert.deepEqual(view(2), {});
  for (let day = 3; day <= 31; day++) {
    send(day); send(day, 'bobby', 'alice'); send(day); send(day, 'bobby', 'alice');
    const days = day - 1;
    if (days < 3) assert.deepEqual(view(day), {});
    else {
      assert.equal(view(day, 'bobby').alice.days, days);
      assert.equal(view(day).bobby.stage, days >= 30 ? 4 : days >= 15 ? 3 : days >= 7 ? 2 : 1);
    }
  }
  assert.equal(view(32).bobby.days, 30);
  assert.deepEqual(view(33), {});
  assert.deepEqual(view(33, 'other'), {});
  for (const day of [34, 35, 36]) {
    send(day); send(day, 'bobby', 'alice');
    if (day < 36) assert.deepEqual(view(day), {});
  }
  assert.deepEqual(view(36).bobby, { days: 3, record: 30, lastDay: 36, stage: 1 });
  assert.equal(connectionDay(Date.parse('2026-12-04T00:00:00Z')),
    connectionDay(Date.parse('2026-12-03T23:59:59Z')) + 1);
});

test('migration drops unverifiable series and uses only qualified dated receipts', () => {
  const now = Date.parse('2026-12-04T10:00:00Z');
  const today = connectionDay(now);
  const state = { receipts: {}, receiptAt: {}, delivery: {} };
  const add = (from, to, day, id) => {
    const ref = `${from}:device:${id}`;
    state.receipts[ref] = 'accepted';
    state.receiptAt[ref] = day * 86400000;
    state.delivery[ref] = { from, devices: [{ account: to }] };
  };
  for (const day of [today - 2, today - 1, today]) {
    recordConnection(state, 'alice', 'oldpeer', day);
    recordConnection(state, 'oldpeer', 'alice', day);
    add('alice', 'bobby', day, CONNECTION_MESSAGE_PREFIX + day.toString(16).padStart(38, '0'));
    add('bobby', 'alice', day, CONNECTION_MESSAGE_PREFIX + day.toString(16).padStart(38, '0'));
    add('oldpeer', 'alice', day, day.toString(16).padStart(64, '0'));
  }
  migrateConnections(state, now);
  assert.deepEqual(connectionsFor(state, 'alice', today), {
    bobby: { days: 3, record: 3, lastDay: today, stage: 1 },
  });
  assert.equal(Object.keys(state.receipts).length, 9);
  migrateConnections(state, now);
  assert.equal(connectionsFor(state, 'bobby', today).alice.record, 3);
});

test('relay records signed mutual messages for their participants and rejects arbitrary peer reads', async t => {
  const dataDir = await mkdtemp(path.join(tmpdir(), 'shade-connections-'));
  const storageSecret = randomBytes(32).toString('hex');
  let relay = await fixture({ dataDir, storageSecret });
  t.after(async () => {
    await relay.close();
    await rm(dataDir, { recursive: true, force: true });
  });
  const alice = await identity('connection_a');
  const bobby = await identity('connection_b');
  let ac = await relay.login('synthetic-connection-alice');
  const bc = await relay.login('synthetic-connection-bobby');
  await register(relay, alice, ac);
  await register(relay, bobby, bc);
  const send = async (from, to, cookie, qualified) => {
    const payload = await sealMessage('Е2ЕЕ', [from.manifest], [to.manifest], from.session, trust(from, to), Date.now(), qualified);
    const reply = await operation(relay, from, cookie, 'send', payload);
    assert.equal(reply.result.accepted, true);
    return payload;
  };
  const views = async (who, cookie) => {
    const reply = await operation(relay, who, cookie, 'chat.connections', null);
    assert.equal(reply.response.status, 200);
    return reply.result.connections;
  };
  const first = await send(alice, bobby, ac, true);
  await send(bobby, alice, bc, false);
  assert.equal(relay.registry.exportSnapshot().chatConnections['connection_a:connection_b'].lastDay, null);
  await send(bobby, alice, bc, true);
  assert.deepEqual(await views(alice, ac), {});
  assert.deepEqual(await views(bobby, bc), {});
  const retry = await operation(relay, alice, ac, 'send', first);
  assert.equal(retry.result.duplicate, true);
  assert.equal(relay.registry.exportSnapshot().chatConnections['connection_a:connection_b'].record, 1);
  const denied = await operation(relay, alice, ac, 'chat.connections', { account: 'connection_b' });
  assert.equal(denied.response.status, 400);
  await relay.close();
  relay = await fixture({ dataDir, storageSecret });
  ac = await relay.login('synthetic-connection-alice');
  assert.equal(relay.registry.exportSnapshot().chatConnections['connection_a:connection_b'].record, 1);
});
