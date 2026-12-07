#!/usr/bin/env node
// Shade v2 store backup / restore tool (extracted from the retired v1->v2
// migration CLI; the v1 bridge is gone, these two commands are v2-only).
//
//   node tools/v2-backup.mjs <command> [options]
//
// Commands:
//   checkpoint      Export the current target snapshot as a verified backup.
//                   --target <v2-data-dir> --out <checkpoint-dir>
//   replay-restore  Restore an OLDER backup into the target while replaying
//                   the newer live state (messages/ACKs/retracts/directory
//                   revisions created after the backup point survive). The
//                   live snapshot is backed up first; conflicts fail closed.
//                   --target <v2-data-dir> --backup <dir|device-v2.enc> --confirm
//
// Secrets come from an environment variable (default ALPHA_STORAGE_SECRET,
// override with --secret-env) and are never printed.
import { parseArgs } from 'node:util';
import path from 'node:path';
import { createPublicKey } from 'node:crypto';
import { alphaStore, readAlphaSnapshot } from '../multidevice/alpha-store.mjs';
import { createDeviceRegistry } from '../multidevice/registry.mjs';
import { mergeRollbackSnapshots } from '../multidevice/rollback-journal.mjs';

const { values: opts, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    target: { type: 'string' },
    out: { type: 'string' },
    backup: { type: 'string' },
    'secret-env': { type: 'string', default: 'ALPHA_STORAGE_SECRET' },
    confirm: { type: 'boolean', default: false },
  },
});
const command = positionals[0];
const fail = message => { console.error(JSON.stringify({ ok: false, error: message })); process.exit(1); };
const report = value => console.log(JSON.stringify(value, null, 2));

function targetSecret() {
  const secret = process.env[opts['secret-env']];
  if (!secret || secret.length < 32) fail(`Set ${opts['secret-env']} (32+ chars) for the target store`);
  return secret;
}

async function openTarget({ write }) {
  if (!opts.target) fail('--target <v2-data-dir> required');
  const secret = targetSecret();
  if (!write) return { snapshot: await readAlphaSnapshot(opts.target, secret), store: null, secret };
  const store = await alphaStore(opts.target, secret);
  try {
    return { snapshot: await store.load(), store, secret };
  } catch (e) { await store.close(); throw e; }
}

// Full cryptographic re-verification of a snapshot. Migrated (legacy) accounts
// are seeded from the snapshot's own immutable roots, exactly like alpha.mjs.
async function verifySnapshot(snapshot) {
  const users = new Map();
  for (const [account, record] of Object.entries(snapshot?.accounts || {})) {
    if (!record.legacy) continue;
    const pem = createPublicKey({ key: Buffer.from(record.root, 'base64'), format: 'der', type: 'spki' })
      .export({ type: 'spki', format: 'pem' });
    users.set(account, { publicKey: pem, googleSub: record.googleSub || null });
  }
  return createDeviceRegistry({ users, snapshot, persist: async () => true,
    verifyGoogle: async () => { throw new Error('Google verification is not available in the backup CLI'); } });
}

async function main() {
  switch (command) {
    case 'checkpoint': {
      if (!opts.out) fail('--out <checkpoint-dir> required');
      const { snapshot } = await openTarget({ write: false });
      if (!snapshot) fail('Target store is empty; nothing to checkpoint');
      const outStore = await alphaStore(opts.out, targetSecret());
      try { await outStore.save(snapshot); } finally { await outStore.close(); }
      report({ ok: true, command, out: path.join(path.resolve(opts.out), 'device-v2.enc'),
        accounts: Object.keys(snapshot.accounts || {}).length });
      break;
    }
    case 'replay-restore': {
      if (!opts.backup) fail('--backup <older device-v2.enc file or dir> required');
      if (!opts.confirm) fail('replay-restore changes the target store; pass --confirm');
      const secret = targetSecret();
      const backupPath = path.resolve(opts.backup);
      const backupDir = backupPath.endsWith('.enc') ? path.dirname(backupPath) : backupPath;
      const restored = await readAlphaSnapshot(backupDir, secret);
      if (!restored) fail('Backup snapshot not found');
      const { snapshot: live, store } = await openTarget({ write: true });
      if (!live) fail('Target store is empty; use snapshot-restore instead of replay');
      try {
        // Pure merge first: any conflict aborts before anything is written.
        const { snapshot: merged, stats } = mergeRollbackSnapshots({ restored, live });
        await verifySnapshot(merged);
        const stamp = new Date().toISOString().replace(/[:.]/g, '-');
        const safetyDir = path.join(path.resolve(opts.target), 'rollback-backups', `${stamp}-pre-replay`);
        const safety = await alphaStore(safetyDir, secret);
        try { await safety.save(live); } finally { await safety.close(); }
        await store.save(merged);
        report({ ok: true, command, stats,
          liveBackup: path.join(safetyDir, 'device-v2.enc'),
          restoredFrom: path.join(backupDir, 'device-v2.enc') });
      } finally { await store?.close(); }
      break;
    }
    default:
      fail(`Unknown command: ${command || '(none)'}; see the header of this file`);
  }
}

main().catch(e => fail(e?.message || 'backup command failed'));
