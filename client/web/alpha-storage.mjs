import { encryptRecord, decryptRecord } from './device_crypto.mjs';

// Durability model (WebKit last-transaction risk):
// 1. Deletion journal: refs removed from the state are recorded atomically
//    with the state change and re-applied on every read, so a lost final
//    commit can never resurrect a deleted message.
// 2. Re-commit: every critical write is committed twice in separate
//    transactions (with meta flushes); losing the LAST transaction still
//    leaves the identical earlier commit durable. No timing assumptions.
const DELETION_TTL_MS = 7 * 24 * 60 * 60 * 1000;

// WebKit flushes BOTH IndexedDB and localStorage asynchronously (StorageTracker);
// an abrupt reload/kill inside the flush window can lose the last batch, and
// fresh IDB connections read the in-memory server state, NOT disk. The deletion
// journal is written to localStorage FIRST (refs only, no message content;
// same-origin trust model already applies to the vault) and re-warmed for a few
// seconds so a disk sync lands while the page lives. The IDB journal remains a
// second copy. readState merges both.
const journalKey = id => `shade-alpha-deletions:${id}`;
function readLocalJournal(id) {
  try {
    if (typeof localStorage === 'undefined') return [];
    const parsed = JSON.parse(localStorage.getItem(journalKey(id)) || '[]');
    const entries = Array.isArray(parsed) ? parsed : (parsed?.entries || []);
    return entries.filter(e => e && typeof e.ref === 'string');
  } catch { return []; }
}
function writeLocalJournal(id, entries, tick = 0) {
  try {
    if (typeof localStorage === 'undefined') return;
    // tick varies every rewrite so WebKit's StorageTracker sees a real change
    // and schedules a disk sync even when the entry set is unchanged.
    localStorage.setItem(journalKey(id), JSON.stringify({ entries, tick }));
  } catch { /* private mode/quota: IDB journal still applies */ }
}
function mergeJournalEntries(existing, removed) {
  const cutoff = Date.now() - DELETION_TTL_MS;
  const byRef = new Map();
  for (const entry of [...existing, ...removed]) {
    if (entry.at >= cutoff) byRef.set(entry.ref, entry);
  }
  return [...byRef.values()];
}

async function database() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open('shade-alpha-state', 3);
    request.onupgradeneeded = event => {
      const db = request.result;
      if (event.oldVersion < 1) db.createObjectStore('states', { keyPath: 'id' });
      if (event.oldVersion < 2) db.createObjectStore('meta', { keyPath: 'id' });
      if (event.oldVersion < 3) db.createObjectStore('deletions', { keyPath: 'ref' });
    };
    request.onsuccess = () => {
      const db = request.result;
      // Another tab upgrading the database must not be blocked by this connection.
      db.onversionchange = () => db.close();
      // Ask for persistent storage (eviction protection); best-effort.
      try { navigator.storage?.persist?.(); } catch { /* unsupported */ }
      resolve(db);
    };
    request.onerror = () => reject(Error('Хранилище недоступно. Ключи не заменены.'));
    request.onblocked = () => reject(Error('Закройте другие вкладки Shade.'));
  });
}
function txDone(tx) {
  return new Promise((resolve, reject) => {
    tx.oncomplete = resolve;
    tx.onabort = () => reject(Error(tx.error?.message || 'Транзакция хранилища прервана.'));
    tx.onerror = () => {};
  });
}
// A follow-up meta transaction forces the preceding commit toward durable
// storage; explicit tx.commit() accelerates the commit itself.
async function durabilityFlush(db) {
  const tx = db.transaction('meta', 'readwrite');
  tx.objectStore('meta').put({ id: 'flush', at: Date.now() });
  if (typeof tx.commit === 'function') tx.commit();
  await txDone(tx);
}
async function readRaw(db, id, table = 'states') {
  const tx = db.transaction(table, 'readonly');
  const req = tx.objectStore(table).get(id);
  const done = txDone(tx);
  const result = await new Promise(resolve => { req.onsuccess = () => resolve(req.result); });
  await done;
  return result;
}
const readMarksKey = session => `read-marks:${session.id}`;
const readMarksRecord = 'read-marks';

export function mergeReadMarks(...sources) {
  const merged = Object.create(null);
  for (const source of sources) {
    for (const [account, until] of Object.entries(source ?? {})) {
      if (/^[a-z0-9_]{3,32}$/.test(account) && Number.isSafeInteger(until) && until > 0) {
        merged[account] = Math.max(merged[account] ?? 0, until);
      }
    }
  }
  return merged;
}

export async function readReadMarks(session) {
  const db = await database();
  try {
    const stored = await readRaw(db, readMarksKey(session), 'meta');
    return stored ? await decryptRecord(session, readMarksRecord, stored.encrypted) : {};
  } finally { db.close(); }
}

// Keep read cursors out of the history transaction and network queue. CAS
// merges independent writes from multiple windows of the same browser.
export async function saveReadMarks(session, updates) {
  const id = readMarksKey(session);
  const marks = mergeReadMarks(updates);
  if (Object.keys(marks).length === 0) return;
  const db = await database();
  try {
    for (let attempt = 0; attempt < 8; attempt++) {
      const previous = await readRaw(db, id, 'meta');
      const saved = previous
        ? await decryptRecord(session, readMarksRecord, previous.encrypted) : {};
      if (Object.entries(marks).every(([peer, until]) =>
        Object.hasOwn(saved, peer) && saved[peer] >= until)) return;
      const revision = previous?.revision ?? 0;
      const encrypted = await encryptRecord(session, readMarksRecord, mergeReadMarks(saved, marks));
      const tx = db.transaction('meta', 'readwrite');
      const store = tx.objectStore('meta');
      const current = store.get(id);
      let committed = false;
      current.onsuccess = () => {
        if ((current.result?.revision ?? 0) !== revision) return;
        store.put({ id, revision: revision + 1, encrypted });
        committed = true;
      };
      await txDone(tx);
      if (committed) {
        await durabilityFlush(db);
        return;
      }
    }
    throw Error('Не удалось сохранить отметки о прочтении.');
  } finally { db.close(); }
}

async function readDeletions(db, id) {
  const tx = db.transaction('deletions', 'readonly');
  const req = tx.objectStore('deletions').getAll();
  const done = txDone(tx);
  const result = await new Promise(resolve => { req.onsuccess = () => resolve(req.result || []); });
  await done;
  // Legacy string keys have no trustworthy owner. Retain their original
  // protection until expiry; never infer a vault from the message sender.
  return result.flatMap(({ ref, at }) => {
    if (typeof ref === 'string') return [{ ref, at }];
    return Array.isArray(ref) && ref[0] === id ? [{ ref: ref[1], at }] : [];
  });
}
// A media row has a UI-only ref; the relay and outbox use one ref per chunk.
// Apply the same rule to a live deletion and to a journal replay after reload.
export function withoutMessages(value, refs) {
  const removed = new Set(refs);
  const messages = (value.messages || []).filter(message => {
    const chunks = message.chunkRefs ?? message.mediaRefs;
    if (!removed.has(message.ref) && !chunks?.some(r => removed.has(r))) return true;
    for (const r of chunks ?? []) removed.add(r);
    return false;
  });
  const outbox = (value.outbox || []).filter(m => !removed.has(`${m.from}:${m.deviceId}:${m.id}`));
  return { ...value, messages, outbox };
}
function applyDeletions(value, deletions) {
  if (!value || !deletions.length) return value;
  return withoutMessages(value, deletions.map(d => d.ref));
}
export async function readState(session) {
  const db = await database();
  let stored, deletions;
  try {
    stored = await readRaw(db, session.id);
    deletions = await readDeletions(db, session.id);
  } finally { db.close(); }
  if (!stored) return { revision: 0, value: null };
  const value = await decryptRecord(session, 'state', stored.encrypted);
  const merged = mergeJournalEntries(deletions, readLocalJournal(session.id));
  return { revision: stored.revision, value: applyDeletions(value, merged) };
}
// Publish tombstones only once this writer owns the revision. A stale
// compare-and-swap must not hide another tab's messages via localStorage.
function journalRemovals(id, removed) {
  writeLocalJournal(id, mergeJournalEntries(readLocalJournal(id), removed), 0);
  // Keep the journal dirty for ~3s so a WebKit disk sync lands while the page lives.
  let tick = 0;
  const rewarm = setInterval(() => {
    writeLocalJournal(id, readLocalJournal(id), ++tick);
    if (tick >= 8) clearInterval(rewarm);
  }, 400);
}
export async function writeState(session, value, revision) {
  const encrypted = await encryptRecord(session, 'state', value);
  if (encrypted.ciphertext.length > 32 * 1024 * 1024) throw Error('Локальная история достигла лимита альфы.');
  const db = await database();
  try {
    // Detect removals against the currently stored state BEFORE the write tx
    // (async decryption must not run inside an active IDB transaction).
    const previous = await readRaw(db, session.id);
    let removed = [];
    if (previous && (previous.revision || 0) === revision) {
      const oldValue = await decryptRecord(session, 'state', previous.encrypted);
      const nextRefs = new Set((value.messages || []).map(m => m.ref));
      removed = (oldValue.messages || [])
        .filter(m => !nextRefs.has(m.ref))
        .map(m => ({ ref: m.ref, at: Date.now() }));
    }
    const record = { id: session.id, revision: revision + 1, encrypted };
    const commit = async expectedRevision => {
      const tx = db.transaction(['states', 'deletions'], 'readwrite');
      const store = tx.objectStore('states');
      const req = store.get(session.id);
      let casConflict = false;
      req.onsuccess = () => {
        if ((req.result?.revision || 0) !== expectedRevision) { casConflict = true; tx.abort(); return; }
        // Preserve the WebKit journal-before-commit guarantee, but never publish
        // a rejected tab's deletions (or re-publish them on the second commit).
        if (expectedRevision === revision && removed.length) journalRemovals(session.id, removed);
        store.put(record);
        const delStore = tx.objectStore('deletions');
        // The sender and recipient store the same ref in separate vaults.
        // An array is a valid IndexedDB key under the existing "ref" keyPath.
        for (const entry of removed) delStore.put({ ref: [session.id, entry.ref], at: entry.at });
        // Prune expired journal entries inside the same atomic commit.
        const all = delStore.getAll();
        all.onsuccess = () => {
          const cutoff = Date.now() - DELETION_TTL_MS;
          for (const entry of all.result || []) if (entry.at < cutoff) delStore.delete(entry.ref);
        };
        if (typeof tx.commit === 'function') tx.commit();
      };
      try {
        await txDone(tx);
      } catch (error) {
        if (casConflict) {
          throw Error('История изменена в другой вкладке или хранилище заполнено. Перезагрузите Shade.');
        }
        throw error;
      }
    };
    await commit(revision);
    await durabilityFlush(db);
    // Re-commit the identical record in a fresh transaction: if the platform
    // loses the last transaction, the earlier identical commit survives.
    await commit(revision + 1);
    await durabilityFlush(db);
    const check = await readRaw(db, session.id);
    if ((check?.revision || 0) !== revision + 1) {
      throw Error('Хранилище не подтвердило запись. Повторите действие.');
    }
    // WebKit flushes commits to disk asynchronously (no JS sync primitive).
    // Background convergence: once a fresh connection still sees stale data
    // after the flush window, rewrite the identical record so durability is
    // achieved while the page lives. The deletion journal protects removals
    // even if the final commit is lost to an abrupt kill.
    ensureDurable(session.id, record, revision + 1);
  } finally { db.close(); }
  return revision + 1;
}
// The comparison and put must share a readwrite transaction. Otherwise a
// delayed flush can replace another tab's newer history and signed outbox.
async function recommit(db, id, selectRecord) {
  const tx = db.transaction('states', 'readwrite');
  const store = tx.objectStore('states');
  const current = store.get(id);
  let written = false;
  current.onsuccess = () => {
    const record = selectRecord(current.result);
    if (!record) return;
    store.put(record);
    written = true;
    if (typeof tx.commit === 'function') tx.commit();
  };
  await txDone(tx);
  if (written) await durabilityFlush(db);
  return written;
}
// Hiding a page is not a state mutation. Reuse the committed ciphertext,
// never serialize a tab's stale or partially edited copy. No guarantee against
// abrupt kill inside the platform flush window — see PHYSICAL_DEVICE_TEST_PLAN.md.
export async function refreshDurability(session, value, revision) {
  if (!session || !value || !Number.isSafeInteger(revision) || revision < 1) return;
  const db = await database();
  try {
    const written = await recommit(db, session.id, current =>
      current?.revision === revision ? current : null);
    if (written) writeLocalJournal(session.id, readLocalJournal(session.id), Date.now());
  } finally { db.close(); }
}
function ensureDurable(id, record, expectedRevision) {
  setTimeout(async () => {
    try {
      for (let attempt = 0; attempt < 2; attempt++) {
        const db = await database();
        try {
          const restored = await recommit(db, id, current =>
            (current?.revision ?? 0) < expectedRevision ? record : null);
          if (!restored) return;
        } finally { db.close(); }
        await new Promise(r => setTimeout(r, 1200));
      }
    } catch { /* best-effort convergence; journal still protects deletions */ }
  }, 1200);
}
