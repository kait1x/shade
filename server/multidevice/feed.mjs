import fs from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import path from 'node:path';
import sharp from 'sharp';
import { ACCOUNT, check } from '../../client/web/protocol/device-v2.mjs';

const POST_ID = /^[a-f0-9]{32}$/;
const PAGE_SIZE = 15;
const MAX_POSTS_PER_ACCOUNT = 200;
const MAX_FOLLOWS = 500;
const operations = new Set([
  'feed.list', 'feed.people', 'feed.follow', 'feed.create',
  'feed.like', 'feed.photo', 'feed.delete', 'feed.profile', 'feed.profile.save', 'feed.video'
]);

const emptyFeed = () => ({ posts: {}, following: {} });
const follows = (state, reader, author) => (state.following['@' + reader] || []).includes(author);
const project = (post, viewer) => ({
  id: post.id, author: post.author, text: post.text, createdAt: post.createdAt,
  hasPhoto: post.hasPhoto, ...(post.hasVideo ? { hasVideo: true } : {}), likes: post.likedBy.length, liked: post.likedBy.includes(viewer)
});

// Keep the signed JSON request below the relay's existing body limit.
const MAX_VIDEO_BYTES = 1100000;
function postVideo(value) {
  check(typeof value === 'string' && value.length <= Math.ceil(MAX_VIDEO_BYTES / 3) * 4 &&
    /^[A-Za-z0-9+/]+={0,2}$/.test(value), 'Invalid post video');
  const bytes = Buffer.from(value, 'base64');
  check(bytes.length <= MAX_VIDEO_BYTES, 'Invalid post video');
  let offset = 0;
  let metadata = false;
  let media = false;
  check(bytes.length >= 16 && bytes.toString('ascii', 4, 8) === 'ftyp', 'Invalid MP4');
  while (offset + 8 <= bytes.length) {
    const size = bytes.readUInt32BE(offset);
    const type = bytes.toString('ascii', offset + 4, offset + 8);
    check(size >= 8 && offset + size <= bytes.length, 'Invalid MP4');
    if (type === 'moov') metadata = true;
    if (type === 'mdat' && size > 8) media = true;
    offset += size;
  }
  check(offset === bytes.length && metadata && media, 'Invalid MP4');
  return bytes;
}

export const isFeedOperation = op => operations.has(op);

export function feedVideoPath(dataDir, id) {
  check(typeof id === 'string' && POST_ID.test(id), 'Invalid post ID');
  return path.resolve(dataDir, 'feed-photos', id + '.mp4');
}

export function createFeed({ registry, dataDir, publicHandles }) {
  const directory = path.join(dataDir, 'feed-photos');
  const banners = path.join(dataDir, 'profile-banners');
  const bannerPath = name => path.join(banners, name + '.jpg');
  const photoPath = id => path.join(directory, id + '.jpg');
  const videoPath = id => feedVideoPath(dataDir, id);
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
    const publicProfile = async (state, author) => {
      let profile = registry.socialProfile(author);
      let banner = null;
      if (profile?.bannerFile) {
        try {
          banner = await fs.readFile(bannerPath(profile.bannerFile), 'base64');
        } catch (error) {
          const latest = registry.socialProfile(author);
          if (error.code !== 'ENOENT' || latest?.revision === profile.revision) throw error;
          profile = latest;
          if (profile?.bannerFile) banner = await fs.readFile(bannerPath(profile.bannerFile), 'base64');
        }
      }
      return {
        bio: profile?.bio || '',
        banner,
        alignment: profile?.alignment ?? 0,
        revision: profile?.revision ?? 0,
        posts: Object.values(state.posts).filter(post => post.author === author).length,
        followers: Object.values(state.following).filter(accounts => accounts.includes(author)).length,
        followingCount: (state.following['@' + author] || []).length,
        following: author !== viewer && follows(state, viewer, author),
      };
    };
    switch (op) {
      case 'feed.profile':
        return publicProfile(snapshot(), enrolled(body?.author));
      case 'feed.profile.save': {
        const { bio, banner, alignment, revision } = body || {};
        check(body && Object.keys(body).every(key => ['bio', 'banner', 'alignment', 'revision'].includes(key)),
          'Invalid profile details');
        check(typeof bio === 'string' && bio.length <= 280 &&
          typeof alignment === 'number' && Number.isFinite(alignment) && Math.abs(alignment) <= 1 &&
          Number.isSafeInteger(revision) && revision >= 0, 'Invalid profile details');
        let image;
        if (banner != null) {
          check(typeof banner === 'string' && banner.length <= 400000 &&
            /^[A-Za-z0-9+/]+={0,2}$/.test(banner), 'Invalid profile banner');
          try {
            const source = sharp(Buffer.from(banner, 'base64'), { limitInputPixels: 4000000 });
            check((await source.metadata()).format === 'jpeg', 'Invalid profile banner');
            const jpeg = await source.rotate().resize(1280, 960, {
              fit: 'inside', withoutEnlargement: true
            }).jpeg({ quality: 74 }).toBuffer();
            check(jpeg.length <= 300000, 'Invalid profile banner');
            image = jpeg;
          } catch { throw Error('Invalid profile banner'); }
        } else if (banner === null) image = null;
        let created;
        let removed;
        try {
          if (image) {
            created = randomUUID();
            await fs.mkdir(banners, { recursive: true, mode: 0o700 });
            await fs.writeFile(bannerPath(created), image, { mode: 0o600, flag: 'wx', flush: true });
          }
          await registry.updateState(next => {
            next.socialProfiles ||= {};
            const key = '@' + viewer;
            const previous = next.socialProfiles[key];
            check((previous?.revision ?? 0) === revision, 'Profile changed on another device');
            if (image !== undefined) removed = previous?.bannerFile;
            next.socialProfiles[key] = { bio: bio.trim(),
              bannerFile: image === undefined ? previous?.bannerFile ?? null : created ?? null,
              alignment, revision: revision + 1 };
          });
        } catch (error) {
          if (created) await fs.unlink(bannerPath(created)).catch(() => {});
          throw error;
        }
        if (removed) await fs.unlink(bannerPath(removed)).catch(() => {});
        return publicProfile(snapshot(), viewer);
      }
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
        const mediaOnly = author !== null && body?.mediaOnly === true;
        check(before == null || (Number.isSafeInteger(before.createdAt) && before.createdAt > 0 &&
          typeof before.id === 'string' && POST_ID.test(before.id)), 'Invalid feed cursor');
        const subscriptions = new Set(state.following['@' + viewer] || []);
        const rows = Object.values(state.posts).filter(post => {
          const visible = author ? post.author === author : post.author === viewer || subscriptions.has(post.author);
          return visible && (!mediaOnly || post.hasPhoto || post.hasVideo) && (!before || post.createdAt < before.createdAt ||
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
        const { id, text, photo, video } = body || {};
        check(typeof id === 'string' && POST_ID.test(id), 'Invalid post ID');
        check(typeof text === 'string' && text.length <= 4000, 'Invalid post text');
        check(text.trim() || photo || video, 'Empty post');
        check(!(photo && video), 'Only one attachment per post');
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
        const mp4 = video == null ? null : postVideo(video);
        return mutate(async next => {
          check(!next.deleted?.[id], 'Post ID already used');
          const prior = next.posts[id];
          if (prior) {
            check(prior.author === viewer, 'Post ID already used');
            return project(prior, viewer);
          }
          check(Object.values(next.posts).filter(post => post.author === viewer).length < MAX_POSTS_PER_ACCOUNT,
            'Post capacity');
          if (jpeg || mp4) {
            await fs.mkdir(directory, { recursive: true, mode: 0o700 });
            await fs.writeFile(jpeg ? photoPath(id) : videoPath(id), jpeg || mp4, { mode: 0o600, flush: true });
          }
          const post = { id, author: viewer, text: text.trim(), createdAt: Date.now(),
            hasPhoto: Boolean(jpeg), ...(mp4 ? { hasVideo: true } : {}), likedBy: [] };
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
      case 'feed.video': {
        const post = requirePost(snapshot(), body?.id);
        check(post.hasVideo, 'Post has no video');
        if (body.stream === true) return { available: true };
        const video = await fs.readFile(videoPath(post.id));
        return { video: video.toString('base64') };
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
        for (const media of [photoPath(id), videoPath(id)]) {
          await fs.unlink(media).catch(error => {
            if (error.code !== 'ENOENT') console.error('[feed] Could not remove deleted media');
          });
        }
        return { deleted: true };
      }
    }
  };
}
