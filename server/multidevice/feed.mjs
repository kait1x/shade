import fs from 'node:fs/promises';
import path from 'node:path';
import sharp from 'sharp';
import { ACCOUNT, check } from '../../client/web/protocol/device-v2.mjs';

const POST_ID = /^[a-f0-9]{32}$/;
const PAGE_SIZE = 15;
const MAX_POSTS_PER_ACCOUNT = 200;
const MAX_FOLLOWS = 500;
const operations = new Set([
  'feed.list', 'feed.people', 'feed.follow', 'feed.create',
  'feed.like', 'feed.photo', 'feed.delete'
]);

const emptyFeed = () => ({ posts: {}, following: {} });
const follows = (state, reader, author) => (state.following['@' + reader] || []).includes(author);
const project = (post, viewer) => ({
  id: post.id, author: post.author, text: post.text, createdAt: post.createdAt,
  hasPhoto: post.hasPhoto, likes: post.likedBy.length, liked: post.likedBy.includes(viewer)
});

export const isFeedOperation = op => operations.has(op);

export function createFeed({ registry, dataDir, publicHandles }) {
  const directory = path.join(dataDir, 'feed-photos');
  const photoPath = id => path.join(directory, id + '.jpg');
  const enrolled = account => {
    check(typeof account === 'string' && ACCOUNT.test(account), 'Invalid feed account');
    check(registry.directory(account).history.length > 0, 'Unknown feed account');
    return account;
  };
  const requirePost = (state, id) => {
    check(typeof id === 'string' && POST_ID.test(id), 'Invalid post ID');
    const post = state.posts[id];
    check(post, 'Unknown post');
    return post;
  };

  async function mutate(work) {
    let result;
    await registry.updateState(next => {
      result = work(next.feed ||= emptyFeed());
      return result;
    });
    return result;
  }

  return async (op, body, viewer) => {
    const snapshot = () => registry.feedSnapshot() || emptyFeed();
    switch (op) {
      case 'feed.people': {
        const query = body?.query;
        check(typeof query === 'string' && /^[a-z0-9_]{0,32}$/.test(query), 'Invalid feed search');
        const accounts = registry.list().map(user => user.account);
        const people = accounts.map(account => ({ account, handle: publicHandles.handleFor(account) }))
          .filter(person => person.account !== viewer && person.handle !== null &&
            (person.handle.includes(query) || publicHandles.aliasesFor(person.account).some(alias => alias.includes(query))))
          .sort((a, b) => a.handle.localeCompare(b.handle)).slice(0, 25);
        return { accounts: people.map(person => person.account), people,
          exact: query ? publicHandles.resolve(query, accounts) : null };
      }
      case 'feed.list': {
        const state = snapshot();
        const author = body?.author == null ? null : enrolled(body.author);
        const before = body?.before;
        check(before == null || (Number.isSafeInteger(before.createdAt) && before.createdAt > 0 &&
          typeof before.id === 'string' && POST_ID.test(before.id)), 'Invalid feed cursor');
        const subscriptions = new Set(state.following['@' + viewer] || []);
        const rows = Object.values(state.posts).filter(post => {
          const visible = author ? post.author === author : post.author === viewer || subscriptions.has(post.author);
          return visible && (!before || post.createdAt < before.createdAt ||
            (post.createdAt === before.createdAt && post.id < before.id));
        }).sort((a, b) => b.createdAt - a.createdAt || (a.id < b.id ? 1 : -1));
        const page = rows.slice(0, PAGE_SIZE);
        const last = page.at(-1);
        return {
          posts: page.map(post => ({ ...project(post, viewer), handle: publicHandles.handleFor(post.author) })),
          handle: author === null ? null : publicHandles.handleFor(author),
          aliases: author === null ? [] : publicHandles.aliasesFor(author),
          following: author && follows(state, viewer, author),
          next: rows.length > PAGE_SIZE ? { createdAt: last.createdAt, id: last.id } : null
        };
      }
      case 'feed.follow': {
        const author = enrolled(body?.author);
        check(author !== viewer && typeof body.following === 'boolean', 'Invalid subscription');
        return mutate(next => {
          const key = '@' + viewer;
          const subscriptions = new Set(next.following[key] || []);
          if (body.following) {
            check(subscriptions.has(author) || subscriptions.size < MAX_FOLLOWS, 'Subscription capacity');
            subscriptions.add(author);
          } else subscriptions.delete(author);
          next.following[key] = [...subscriptions];
          return { following: subscriptions.has(author) };
        });
      }
      case 'feed.create': {
        const { id, text, photo } = body || {};
        check(typeof id === 'string' && POST_ID.test(id), 'Invalid post ID');
        check(typeof text === 'string' && text.length <= 4000, 'Invalid post text');
        check(text.trim() || photo, 'Empty post');
        const state = snapshot();
        const existing = state.posts[id];
        if (state.deleted?.[id]) throw Error('Post ID already used');
        if (existing) {
          check(existing.author === viewer, 'Post ID already used');
          return project(existing, viewer);
        }
        let jpeg;
        if (photo !== undefined && photo !== null) {
          check(typeof photo === 'string' && photo.length <= 1066668 &&
            /^[A-Za-z0-9+/]+={0,2}$/.test(photo), 'Invalid post photo');
          try {
            const image = sharp(Buffer.from(photo, 'base64'), { limitInputPixels: 4000000 });
            const meta = await image.metadata();
            check(meta.format === 'jpeg', 'Invalid post photo');
            jpeg = await image.rotate().resize(1280, 1280, { fit: 'inside', withoutEnlargement: true })
              .jpeg({ quality: 80 }).toBuffer();
          } catch { throw Error('Invalid post photo'); }
        }
        return mutate(async next => {
          check(!next.deleted?.[id], 'Post ID already used');
          const prior = next.posts[id];
          if (prior) {
            check(prior.author === viewer, 'Post ID already used');
            return project(prior, viewer);
          }
          check(Object.values(next.posts).filter(post => post.author === viewer).length < MAX_POSTS_PER_ACCOUNT,
            'Post capacity');
          if (jpeg) {
            await fs.mkdir(directory, { recursive: true, mode: 0o700 });
            await fs.writeFile(photoPath(id), jpeg, { mode: 0o600, flush: true });
          }
          const post = { id, author: viewer, text: text.trim(), createdAt: Date.now(),
            hasPhoto: Boolean(jpeg), likedBy: [] };
          next.posts[id] = post;
          return project(post, viewer);
        });
      }
      case 'feed.like': {
        check(typeof body?.liked === 'boolean', 'Invalid like');
        return mutate(next => {
          const post = requirePost(next, body.id);
          const likedBy = new Set(post.likedBy);
          if (body.liked) likedBy.add(viewer);
          else likedBy.delete(viewer);
          post.likedBy = [...likedBy];
          return project(post, viewer);
        });
      }
      case 'feed.photo': {
        const post = requirePost(snapshot(), body?.id);
        check(post.hasPhoto, 'Post has no photo');
        const photo = await fs.readFile(photoPath(post.id));
        return { photo: photo.toString('base64') };
      }
      case 'feed.delete': {
        const id = body?.id;
        await mutate(next => {
          if (typeof id === 'string' && POST_ID.test(id) && next.deleted?.[id] === viewer) return;
          const post = requirePost(next, id);
          check(post.author === viewer, 'Only the author can delete this post');
          delete next.posts[id];
          // Keep the ID reserved while the write commits and the image is removed.
          next.deleted ||= {};
          next.deleted[id] = viewer;
        });
        await fs.unlink(photoPath(id)).catch(error => {
          if (error.code !== 'ENOENT') console.error('[feed] Could not remove deleted photo');
        });
        return { deleted: true };
      }
    }
  };
}
