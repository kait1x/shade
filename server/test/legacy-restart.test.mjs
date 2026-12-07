// Regression for the v1 bridge removal: an account migrated from v1 (legacy
// genesis signed by the original RSA key) must survive a server restart with
// NO v1 source and NO injected legacy users. Before the removal, its root was
// only seeded while the bridge was configured. Synthetic keys only.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import { generateKeyPairSync, randomBytes, sign as nodeSign, constants } from 'node:crypto';
import { fixture } from './helpers/alpha-fixture.mjs';
import { legacyRoot } from '../multidevice/registry.mjs';
import { genesisText, manifestText, requestText, hash, fingerprint } from '../../client/web/protocol/device-v2.mjs';
import { createRecoveryBackup } from '../../client/web/device_crypto.mjs';

const signText = (text, privateKey) => nodeSign('sha256',
  Buffer.from(Buffer.from(text, 'utf8').toString('base64')),
  { key: privateKey, padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: 32 }).toString('base64');

async function tempDir() {
  const build = path.resolve('build');
  await fs.mkdir(build, { recursive: true });
  return fs.mkdtemp(path.join(build, 'alpha-legacy-restart-'));
}

async function legacySession(f, account, privateKey) {
  const challenge = await f.request('/api/v2/session/legacy-challenge', { account });
  assert.equal(challenge.response.status, 200);
  const operation = await hash(JSON.stringify(['legacy-session', null]));
  const proof = signText(requestText(account, 'primary', challenge.result.nonce, operation), privateKey);
  const session = await f.request('/api/v2/session/legacy', { account, nonce: challenge.result.nonce, proof });
  assert.equal(session.response.status, 200);
  return session.response.headers.getSetCookie().find(s => s.startsWith('shade-alpha=')).split(';')[0];
}

async function deviceOp(f, account, privateKey, cookie, op) {
  const operation = await hash(JSON.stringify([op, null]));
  const challenge = await f.request('/api/v2/challenge', { account, id: 'primary', operation }, cookie);
  assert.equal(challenge.response.status, 200);
  const nonce = challenge.result.nonce;
  return f.request('/api/v2/operation', { op, body: null, auth: { account, id: 'primary', nonce,
    proof: signText(requestText(account, 'primary', nonce, operation), privateKey) } }, cookie);
}

test('migrated v1 account survives restart without the v1 bridge', { timeout: 120000 }, async () => {
  const account = 'mig_user';
  const key = generateKeyPairSync('rsa', { modulusLength: 4096,
    publicKeyEncoding: { type: 'spki', format: 'pem' }, privateKeyEncoding: { type: 'pkcs8', format: 'pem' } });
  const root = legacyRoot(key.publicKey);
  const dataDir = await tempDir();
  const storageSecret = randomBytes(32).toString('hex');

  const f1 = await fixture({ dataDir, storageSecret,
    legacyUsers: new Map([[account, { publicKey: key.publicKey, googleSub: null }]]) });
  try {
    const cookie = await legacySession(f1, account, key.privateKey);
    const recovery = await createRecoveryBackup(account, root, 'synthetic restart recovery phrase only');
    const now = Date.now();
    const genesis = { version: 2, account, nonce: randomBytes(32).toString('hex'), createdAt: now, legacy: true,
      firstDevice: { id: 'primary', encryptionKey: root, signingKey: root },
      recoveryKey: recovery.publicKey, signature: '' };
    genesis.signature = signText(genesisText(genesis), key.privateKey);
    const manifest = { account, rootFingerprint: await fingerprint(root), revision: 1, previous: '',
      issuedAt: now, expiresAt: now + 86400000, devices: [genesis.firstDevice], signer: 'primary', signature: '' };
    manifest.signature = signText(manifestText(manifest), key.privateKey);
    const enrolled = await f1.request('/api/v2/legacy-enrollment', { genesis, manifest }, cookie);
    assert.equal(enrolled.response.status, 200);
    assert.equal(enrolled.result.revision, 1);
  } finally { await f1.close(); }

  // Restart with no legacyUsers and no v1 source: the migrated account loads
  // from the snapshot's own root, keeps its directory and can still operate.
  const f2 = await fixture({ dataDir, storageSecret });
  try {
    const health = await f2.request('/api/health');
    assert.equal('legacyBridge' in health.result, false);
    const cookie = await legacySession(f2, account, key.privateKey);
    const fetched = await deviceOp(f2, account, key.privateKey, cookie, 'fetch');
    assert.equal(fetched.response.status, 200);
    const removed = await deviceOp(f2, account, key.privateKey, cookie, 'legacy.inbox');
    assert.equal(removed.response.status, 400);
  } finally { await f2.close(); }
});
