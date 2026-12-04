import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { connectionDay, connectionsFor, recordConnection, restoreMissingConnections } from '../multidevice/connections.mjs';
import { fixture, identity, operation, register, trust } from './helpers/alpha-fixture.mjs';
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
  assert.deepEqual(view(2).bobby, { days: 1, record: 1, lastDay: 2, stage: 1 });
  for (let day = 3; day <= 31; day++) {
    send(day); send(day, 'bobby', 'alice'); send(day); send(day, 'bobby', 'alice');
    assert.equal(view(day, 'bobby').alice.days, day - 1);
    const expected = day >= 31 ? 4 : day >= 8 ? 3 : day >= 4 ? 2 : 1;
    assert.equal(view(day).bobby.stage, expected);
  }
  assert.equal(view(32).bobby.days, 30);
  assert.deepEqual(view(33).bobby, { days: 0, record: 30, lastDay: 31, stage: 0 });
  assert.deepEqual(view(33, 'other'), {});
  send(34); send(34, 'bobby', 'alice');
  assert.deepEqual(view(34).bobby, { days: 1, record: 30, lastDay: 34, stage: 1 });
  assert.equal(connectionDay(Date.parse('2026-12-04T00:00:00Z')),
    connectionDay(Date.parse('2026-12-03T23:59:59Z')) + 1);
});

test('historical relay receipts restore missing mutual days without extending a one-way series', () => {
  const now = Date.parse('2026-12-04T10:00:00Z');
  const state = { receipts: {}, receiptAt: {}, delivery: {} };
  const add = (ref, from, to, time) => {
    state.receipts[ref] = 'accepted';
    if (time !== null) state.receiptAt[ref] = Date.parse(time);
    state.delivery[ref] = { from, devices: [{ account: to }] };
  };
  add('today-1', 'alice', 'bobby', '2026-12-04T07:00:00Z');
  add('yesterday-1', 'alice', 'bobby', '2026-12-03T08:00:00Z');
  add('yesterday-2', 'bobby', 'alice', '2026-12-03T09:00:00Z');
  add('one-way', 'alice', 'other', '2026-12-04T09:00:00Z');
  add('undated', 'other', 'alice', null);
  add('expired', 'other', 'alice', '2026-11-20T09:00:00Z');
  const today = connectionDay(now);
  recordConnection(state, 'bobby', 'alice', today);
  restoreMissingConnections(state, now);
  assert.deepEqual(connectionsFor(state, 'alice', today), {
    bobby: { days: 2, record: 2, lastDay: today, stage: 1 },
  });
  assert.deepEqual(connectionsFor(state, 'bobby', today).alice,
    connectionsFor(state, 'alice', today).bobby);
  restoreMissingConnections(state, now);
  assert.equal(connectionsFor(state, 'alice', today).bobby.record, 2);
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
  const send = async (from, to, cookie) => {
    const payload = await sealMessage('Е2ЕЕ', [from.manifest], [to.manifest], from.session, trust(from, to));
    const reply = await operation(relay, from, cookie, 'send', payload);
    assert.equal(reply.result.accepted, true);
    return payload;
  };
  const views = async (who, cookie) => {
    const reply = await operation(relay, who, cookie, 'chat.connections', null);
    assert.equal(reply.response.status, 200);
    return reply.result.connections;
  };
  const first = await send(alice, bobby, ac);
  assert.deepEqual(await views(alice, ac), {});
  await send(bobby, alice, bc);
  assert.equal((await views(alice, ac)).connection_b.days, 1);
  assert.equal((await views(bobby, bc)).connection_a.record, 1);
  const retry = await operation(relay, alice, ac, 'send', first);
  assert.equal(retry.result.duplicate, true);
  assert.equal((await views(alice, ac)).connection_b.days, 1);
  const denied = await operation(relay, alice, ac, 'chat.connections', { account: 'connection_b' });
  assert.equal(denied.response.status, 400);
  await relay.close();
  relay = await fixture({ dataDir, storageSecret });
  ac = await relay.login('synthetic-connection-alice');
  assert.equal((await views(alice, ac)).connection_b.record, 1);
});
