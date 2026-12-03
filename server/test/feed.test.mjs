import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import sharp from 'sharp';
import { fixture, identity, operation, register } from './helpers/alpha-fixture.mjs';

test('open profiles, following, paginated posts, photos and likes survive a relay restart', async t => {
  const dataDir = await mkdtemp(path.join(tmpdir(), 'shade-feed-'));
  const storageSecret = randomBytes(32).toString('hex');
  let relay = await fixture({ dataDir, storageSecret });
  t.after(async () => {
    await relay.close();
    await rm(dataDir, { recursive: true, force: true });
  });

  const alice = await identity('feed_alice');
  const bob = await identity('feed_bob');
  let aliceCookie = await relay.login('synthetic-feed-alice');
  let bobCookie = await relay.login('synthetic-feed-bob');
  await register(relay, alice, aliceCookie);
  await register(relay, bob, bobCookie);

  const asUser = async (user, cookie, op, body, status = 200) => {
    const reply = await operation(relay, user, cookie, op, body);
    assert.equal(reply.response.status, status);
    return reply.result;
  };
  const author = (...args) => asUser(alice, aliceCookie, ...args);
  const reader = (...args) => asUser(bob, bobCookie, ...args);
  const makeId = () => randomBytes(16).toString('hex');

  assert.equal((await relay.request('/api/v2/operation', {op: 'feed.list'})).response.status, 401);
  assert.deepEqual((await reader('feed.people', {query: 'ali'})).accounts, ['feed_alice']);
  const id = makeId();
  const photo = await sharp({create: {width: 100, height: 80, channels: 3, background: '#456789'}})
    .jpeg().toBuffer();
  const input = { id, text: 'Первый пост', photo: photo.toString('base64') };
  const post = await author('feed.create', input);
  assert.equal(post.hasPhoto, true);
  assert.deepEqual(await author('feed.create', input), post);
  await author('feed.create', { id: makeId(), text: ' ', photo: null }, 400);
  await author('feed.create', { id: makeId(), text: '', photo: 'AAAA' }, 400);

  assert.deepEqual((await reader('feed.list', {})).posts, []);
  const profile = await reader('feed.list', { author: 'feed_alice' });
  assert.equal(profile.following, false);
  assert.deepEqual(profile.posts.map(row => row.id), [id]);
  const storedPhoto = await reader('feed.photo', {id});
  assert.equal((await sharp(Buffer.from(storedPhoto.photo, 'base64')).metadata()).width, 100);
  await reader('feed.follow', { author: 'feed_alice', following: true });
  assert.deepEqual((await reader('feed.list', {})).posts.map(row => row.id), [id]);
  assert.equal((await reader('feed.like', { id, liked: true })).likes, 1);
  assert.equal((await reader('feed.like', { id, liked: true })).likes, 1);
  assert.equal((await author('feed.list', {})).posts[0].liked, false);
  await reader('feed.delete', { id }, 400);

  for (let i = 0; i < 16; i++) {
    await author('feed.create', { id: makeId(), text: 'Публикация ' + i });
  }
  const first = await reader('feed.list', {});
  const second = await reader('feed.list', { before: first.next });
  assert.equal(first.posts.length, 15);
  assert.equal(second.posts.length, 2);
  assert.equal(new Set([...first.posts, ...second.posts].map(row => row.id)).size, 17);
  assert.equal(second.next, null);

  await relay.close();
  relay = await fixture({ dataDir, storageSecret });
  aliceCookie = await relay.login('synthetic-feed-alice');
  bobCookie = await relay.login('synthetic-feed-bob');
  const restored = await reader('feed.list', { author: 'feed_alice', before: first.next });
  assert.equal(restored.following, true);
  assert.equal(restored.posts.find(row => row.id === id).liked, true);
  assert.equal((await reader('feed.photo', {id})).photo, storedPhoto.photo);
  assert.equal((await reader('feed.like', {id, liked: false})).likes, 0);
  await reader('feed.follow', {author: 'feed_alice', following: false});
  assert.deepEqual((await reader('feed.list', {})).posts, []);
  await author('feed.delete', {id});
  await author('feed.delete', {id});
  await reader('feed.photo', {id}, 400);
  assert.equal((await reader('feed.list', {author: 'feed_alice', before: first.next})).posts.length, 1);
});
