const DAY_MS = 86400000;
export const connectionDay = clock => Math.floor(clock / DAY_MS);
const pairKey = (from, to) => (from < to ? from + ':' + to : to + ':' + from);

// Use relay acceptance time: retries can't backdate a day and every device
// reads the same calendar. The relay never opens the encrypted payload.
export function recordConnection(state, from, to, today) {
  if (from === to) return;
  const key = pairKey(from, to);
  const rows = state.chatConnections ??= {};
  const row = rows[key] ??= { day: today, sides: 0, current: 0, record: 0, lastDay: null };
  if (today < row.day || row.lastDay === today) return;
  if (today > row.day) {
    row.day = today;
    row.sides = 0;
  }
  row.sides |= from < to ? 1 : 2;
  if (row.sides !== 3) return;
  row.current = row.lastDay === today - 1 ? row.current + 1 : 1;
  row.record = Math.max(row.record, row.current);
  row.lastDay = today;
}

// Fill missing series from dated, accepted relay receipts before their normal
// expiry. Existing records can cover much more history than the receipt window.
export function restoreMissingConnections(state, now) {
  const rows = state.chatConnections ??= {};
  const events = [];
  for (const [ref, time] of Object.entries(state.receiptAt ?? {})) {
    if (!Object.hasOwn(state.receipts, ref) || !Number.isSafeInteger(time) ||
        time <= now - 7 * DAY_MS || time > now) continue;
    const delivery = state.delivery?.[ref];
    const from = delivery?.from, to = delivery?.devices?.[0]?.account;
    if (!from || !to || from === to || rows[pairKey(from, to)]?.lastDay != null) continue;
    events.push({ from, to, day: connectionDay(time) });
  }
  if (!events.length) return;
  // An unfinished tracked day may include a receipt outside the retained set.
  for (const [key, row] of Object.entries(rows)) {
    if (row.lastDay !== null) continue;
    const [first, second] = key.split(':');
    if (row.sides & 1) events.push({ from: first, to: second, day: row.day });
    if (row.sides & 2) events.push({ from: second, to: first, day: row.day });
  }
  const restored = {};
  for (const { from, to, day } of events.sort((a, b) => a.day - b.day)) {
    recordConnection(restored, from, to, day);
  }
  Object.assign(rows, restored.chatConnections);
}

export function connectionsFor(state, viewer, today) {
  const rows = {};
  for (const [key, row] of Object.entries(state.chatConnections ?? {})) {
    if (row.lastDay === null) continue;
    const [first, second] = key.split(':');
    const peer = viewer === first ? second : viewer === second ? first : null;
    if (peer === null) continue;
    const days = today <= row.lastDay + 1 ? row.current : 0;
    const stage = days >= 30 ? 4 : days >= 7 ? 3 : days >= 3 ? 2 : days > 0 ? 1 : 0;
    Object.defineProperty(rows, peer, {
      enumerable: true, value: { days, record: row.record, lastDay: row.lastDay, stage },
    });
  }
  return rows;
}
