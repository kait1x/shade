#!/bin/bash
# Staging backup/rollback drill — ТОЛЬКО /var/lib/shade-staging, синтетика.
# Доказывает операционную процедуру checkpoint -> replay-restore -> health.
set -euo pipefail
export PATH=/opt/node/bin:$PATH
DATA=/var/lib/shade-staging
STAMP=$(ls -1 /opt/shade-staging/releases | sort | tail -1)
CLI=/opt/shade-staging/releases/$STAMP/server/tools/v2-backup.mjs
cd "/opt/shade-staging/releases/$STAMP/server"
set -a; . "$DATA/staging.env"; set +a
DRILL="$DATA/backups/drill-$(date +%Y%m%d-%H%M%S)"

echo "== 1. checkpoint (live store, read-only) =="
node "$CLI" checkpoint --target "$DATA/data" --out "$DRILL"

echo "== 2. stop alpha =="
kill "$(cat $DATA/alpha.pid)" 2>/dev/null || true
sleep 2

echo "== 3. replay-restore (backup -> live, safety backup created) =="
node "$CLI" replay-restore --target "$DATA/data" --backup "$DRILL" --confirm

echo "== 4. restart alpha + health =="
nohup node alpha.mjs > "$DATA/alpha.log" 2>&1 &
echo $! > "$DATA/alpha.pid"
sleep 2
curl -fsS -m 5 http://127.0.0.1:3101/api/health; echo
echo "DRILL_OK"
