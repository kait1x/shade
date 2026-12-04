import { CONNECTION_MESSAGE_PREFIX } from '../../client/web/protocol/device-v2.mjs';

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

// Old records mixed messages with opaque reactions. Keep only history whose
// qualifying type can be established from a signed, accepted message ID.
export function migrateConnections(state, now) {
  if (state.chatConnectionsVersion === 1) return;
  state.chatConnections = {};
  state.chatConnectionsVersion = 1;
  const events = Object.entries(state.receiptAt ?? {}).filter(([ref, time]) =>
    Object.hasOwn(state.receipts, ref) && Number.isSafeInteger(time) &&
    time > now - 7 * DAY_MS && time <= now &&
    ref.split(':').at(-1)?.startsWith(CONNECTION_MESSAGE_PREFIX));
  for (const [ref, time] of events.sort((a, b) => a[1] - b[1])) {
    const delivery = state.delivery?.[ref];
    const to = delivery?.devices?.[0]?.account;
    if (delivery?.from && to) recordConnection(state, delivery.from, to, connectionDay(time));
  }
}

export function connectionsFor(state, viewer, today) {
  const rows = {};
  for (const [key, row] of Object.entries(state.chatConnections ?? {})) {
    if (row.lastDay === null) continue;
    const [first, second] = key.split(':');
    const peer = viewer === first ? second : viewer === second ? first : null;
    if (peer === null) continue;
    const days = today <= row.lastDay + 1 ? row.current : 0;
    if (days < 3) continue;
    const stage = days >= 30 ? 4 : days >= 15 ? 3 : days >= 7 ? 2 : 1;
    Object.defineProperty(rows, peer, {
      enumerable: true, value: { days, record: row.record, lastDay: row.lastDay, stage },
    });
  }
  return rows;
}
