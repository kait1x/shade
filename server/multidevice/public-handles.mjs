import { ACCOUNT, check } from '../../client/web/protocol/device-v2.mjs';

export function createPublicHandles(assignments = {}) {
  check(assignments && typeof assignments === 'object' && !Array.isArray(assignments),
    'Invalid public handle configuration');
  const byAccount = new Map(Object.entries(assignments));
  const byHandle = new Map();
  const profiles = new Map();
  for (const [account, entry] of byAccount) {
    const { handle, aliases = [] } = entry && typeof entry === 'object'
      ? entry : { handle: entry };
    check(ACCOUNT.test(account) && (handle === null ||
      (typeof handle === 'string' && ACCOUNT.test(handle))), 'Invalid public handle');
    check(Array.isArray(aliases) && aliases.length <= 8 && (handle !== null || !aliases.length),
      'Invalid public handle aliases');
    profiles.set(account, { handle, aliases: [...aliases] });
    for (const name of handle === null ? [] : [handle, ...aliases]) {
      check(typeof name === 'string' && ACCOUNT.test(name), 'Invalid public handle alias');
      check(!byHandle.has(name), 'Duplicate public handle');
      // Keep collisions with legacy account IDs explicit.
      check(name === account || byAccount.has(name), 'Public handle displacement must be explicit');
      byHandle.set(name, account);
    }
  }
  return {
    handleFor(account) {
      return profiles.has(account) ? profiles.get(account).handle : account;
    },
    aliasesFor(account) {
      return profiles.get(account)?.aliases ?? [];
    },
    resolve(handle, accounts) {
      const account = byHandle.get(handle) ?? (byAccount.has(handle) ? null : handle);
      return accounts.includes(account) ? account : null;
    },
    transferred(handle) {
      return byHandle.has(handle) && byHandle.get(handle) !== handle;
    },
    reserved(account) {
      return byAccount.has(account) || byHandle.has(account);
    }
  };
}
