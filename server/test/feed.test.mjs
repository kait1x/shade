import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import sharp from 'sharp';
import { sealMessage, openMessage } from '../../client/web/device_crypto.mjs';
import { fixture, identity, operation, register, trust } from './helpers/alpha-fixture.mjs';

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

  const gallery = { author: 'feed_alice', mediaOnly: true };
  assert.deepEqual((await reader('feed.list', gallery)).posts.map(row => row.id), [id]);
  const original = await reader('feed.profile', { author: 'feed_alice' });
  assert.equal(original.posts, 17);
  assert.equal(original.followers, 1);
  assert.equal(original.banner, null);
  const updated = await author('feed.profile.save', {
    revision: 0, bio: '  Привет из SHADE  ', banner: photo.toString('base64'), alignment: .4
  });
  assert.equal(updated.bio, 'Привет из SHADE');
  assert.equal(updated.revision, 1);
  assert.ok(updated.banner);
  assert.deepEqual(await reader('feed.profile', { author: 'feed_alice' }), {
    ...updated, following: true
  });
  await author('feed.profile.save', { revision: 0, bio: '', alignment: 0 }, 400);
  await author('feed.profile.save', { revision: 1, bio: '', banner: 'AAAA', alignment: 0 }, 400);
  await reader('feed.profile.save', {
    author: 'feed_alice', revision: 0, bio: 'Чужой запрос', alignment: 0
  }, 400);
  assert.equal((await reader('feed.profile', { author: 'feed_alice' })).bio, updated.bio);
  await author('feed.create', { id: makeId(), text: '', video: 'AAAA' }, 400);

  await relay.close();
  relay = await fixture({ dataDir, storageSecret });
  aliceCookie = await relay.login('synthetic-feed-alice');
  bobCookie = await relay.login('synthetic-feed-bob');
  const persisted = await reader('feed.profile', { author: 'feed_alice' });
  assert.equal(persisted.banner, updated.banner);
  assert.equal(persisted.alignment, .4);
  const repositioned = await author('feed.profile.save', { revision: 1, bio: persisted.bio, alignment: -.6 });
  assert.equal(repositioned.banner, persisted.banner);
  assert.equal(repositioned.alignment, -.6);
  const removed = await author('feed.profile.save', { revision: 2, bio: '', banner: null, alignment: 0 });
  assert.equal(removed.banner, null);
  assert.equal(removed.bio, '');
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
  const clip = await readFile(new URL('./fixtures/profile-clip.mp4', import.meta.url));
  const videoId = makeId();
  const videoPost = await author('feed.create', {
    id: videoId, text: '', video: clip.toString('base64')
  });
  assert.equal(videoPost.hasVideo, true);
  assert.deepEqual((await reader('feed.list', gallery)).posts.map(row => row.id), [videoId]);
  assert.deepEqual(Buffer.from((await reader('feed.video', { id: videoId })).video, 'base64'), clip);
  const stream = await reader('feed.video', { id: videoId, stream: true });
  assert.match(stream.url, /^\/api\/v2\/feed-media\//);
  assert.equal((await relay.request(stream.url, undefined)).response.status, 401);
  assert.equal((await relay.request(stream.url, undefined, aliceCookie)).response.status, 403);
  const tampered = new URL(stream.url, relay.origin);
  tampered.searchParams.set('expires', String(Date.now() - 1));
  assert.equal((await relay.request(tampered.pathname + tampered.search, undefined, bobCookie)).response.status, 403);
  const { response: partial } = await relay.request(stream.url, undefined, bobCookie, { Range: 'bytes=0-63' });
  assert.equal(partial.status, 206);
  assert.equal(partial.headers.get('cache-control'), 'private, no-store');
  assert.deepEqual(Buffer.from(await partial.arrayBuffer()), clip.subarray(0, 64));
  await reader('feed.delete', { id: videoId }, 400);
  await author('feed.delete', { id: videoId });
  await reader('feed.video', { id: videoId }, 400);
  assert.equal((await relay.request(stream.url, undefined, bobCookie)).response.status, 400);

});

test('public handle resolves to its new owner without changing either signed directory', async t => {
  const dataDir = await mkdtemp(path.join(tmpdir(), 'shade-handles-'));
  const storageSecret = randomBytes(32).toString('hex');
  let relay = await fixture({ dataDir, storageSecret });
  t.after(async () => {
    await relay.close();
    await rm(dataDir, { recursive: true, force: true });
  });
  const old = await identity('old_handle');
  const owner = await identity('new_owner');
  await register(relay, old, await relay.login('synthetic-old-handle-google'));
  await register(relay, owner, await relay.login('synthetic-new-owner-google'));
  await relay.close();
  relay = await fixture({ dataDir, storageSecret,
    publicHandleAssignments: { old_handle: null, extra_name: null,
      new_owner: { handle: 'old_handle', aliases: ['extra_name'] } } });
  const cookie = await relay.login('synthetic-new-owner-google');
  const search = await operation(relay, owner, cookie, 'feed.people', { query: 'old_handle' });
  assert.equal(search.response.status, 200);
  assert.equal(search.result.exact, 'new_owner');
  assert.deepEqual(search.result.people, []);
  const oldCookie = await relay.login('synthetic-old-handle-google');
  const publicSearch = await operation(relay, old, oldCookie, 'feed.people', { query: 'old_handle' });
  assert.deepEqual(publicSearch.result.people, [{ account: 'new_owner', handle: 'old_handle' }]);
  const alias = await operation(relay, old, oldCookie, 'feed.people', { query: 'extra_name' });
  assert.equal(alias.result.exact, 'new_owner');
  assert.deepEqual(alias.result.people, publicSearch.result.people);
  const profile = await operation(relay, old, oldCookie, 'feed.list', { author: 'new_owner' });
  assert.deepEqual(profile.result.aliases, ['extra_name']);
  assert.equal((await relay.request('/api/session', undefined, cookie)).result.handle, 'old_handle');
  assert.equal((await relay.request('/api/session', undefined, oldCookie)).result.handle, null);
  const retiredName = await operation(relay, owner, cookie, 'feed.people', { query: 'new_owner' });
  assert.equal(retiredName.result.exact, null);
  const legacyLookup = await operation(relay, owner, cookie, 'directory', 'old_handle');
  assert.equal(legacyLookup.response.status, 409);
  assert.equal(legacyLookup.result.error, 'public_handle_reassigned');
  const oldDirectory = await operation(relay, owner, cookie, 'directory.by_id', 'old_handle');
  const newDirectory = await operation(relay, owner, cookie, 'directory.by_id', 'new_owner');
  assert.equal(oldDirectory.result.genesis.account, 'old_handle');
  assert.equal(newDirectory.result.genesis.account, 'new_owner');
  assert.notEqual(oldDirectory.result.root, newDirectory.result.root);
  const message = await sealMessage('Existing chat after the handle transfer',
    newDirectory.result.history, oldDirectory.result.history, owner.session, trust(owner, old));
  assert.equal((await operation(relay, owner, cookie, 'send', message)).result.accepted, true);
  const inbox = await operation(relay, old, oldCookie, 'fetch');
  assert.equal(await openMessage(inbox.result[0], old.session, trust(owner, old)),
    'Existing chat after the handle transfer');
});
