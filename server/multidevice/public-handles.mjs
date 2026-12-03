import { ACCOUNT, check } from '../../client/web/protocol/device-v2.mjs';

export function createPublicHandles(assignments = {}) {
  check(assignments && typeof assignments === 'object' && !Array.isArray(assignments),
    'Invalid public handle configuration');
  const byAccount = new Map(Object.entries(assignments));
  const byHandle = new Map();
  for (const [account, handle] of byAccount) {
    check(ACCOUNT.test(account) && (handle === null ||
      (typeof handle === 'string' && ACCOUNT.test(handle))), 'Invalid public handle');
    if (handle === null) continue;
    check(!byHandle.has(handle), 'Duplicate public handle');
    // Make displacement explicit, even if the other account is currently absent.
    check(handle === account || byAccount.has(handle), 'Public handle displacement must be explicit');
    byHandle.set(handle, account);
  }
  return {
    handleFor(account) {
      return byAccount.has(account) ? byAccount.get(account) : account;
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
