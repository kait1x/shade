const DAY_MS = 86400000;
export const connectionDay = clock => Math.floor(clock / DAY_MS);

// Use relay acceptance time: retries can't backdate a day and every device
// reads the same calendar. The relay never opens the encrypted payload.
export function recordConnection(state, from, to, today) {
  if (from === to) return;
  const [first, second] = [from, to].sort();
  const key = first + ':' + second;
  const rows = state.chatConnections ??= {};
  const row = rows[key] ??= { day: today, sides: 0, current: 0, record: 0, lastDay: null };
  if (today < row.day || row.lastDay === today) return;
  if (today > row.day) {
    row.day = today;
    row.sides = 0;
  }
  row.sides |= from === first ? 1 : 2;
  if (row.sides !== 3) return;
  row.current = row.lastDay === today - 1 ? row.current + 1 : 1;
  row.record = Math.max(row.record, row.current);
  row.lastDay = today;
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
