#!/bin/bash
# Shade v2 rollback helper (v2 store only; the v1 bridge and its guard file
# are retired).
#
# 1) replay-restore (PREFERRED): restores an older backup while replaying the
#    newer live state; post-backup messages/ACKs/retracts/device revisions
#    survive (docs/V2_ROLLBACK.md §2). Run with shade-alpha stopped:
#      node tools/v2-backup.mjs replay-restore --target <v2-dir> \
#        --backup <older device-v2.enc> --confirm
#
# 2) snapshot-restore: restores a v2 snapshot backup WITHOUT replay. Requires
#    shade-alpha stopped. Messages queued in v2 after the backup point are LOST
#    from the relay (clients keep their local copies); use only when the live
#    snapshot is unreadable and replay is impossible.
#
# Usage:
#   rollback-v2.sh snapshot-restore <backup-device-v2.enc> <v2-data-dir>
# A code-only rollback to a release without compact snapshot support must
# first stop shade-staging and run the NEW release's converter against its
# protected Alpha environment. This preserves the latest state and receipts:
#   node --env-file=/var/lib/shade-staging/staging.env server/tools/rewrite-alpha-snapshot-legacy.mjs
set -euo pipefail
CMD=${1:?usage: rollback-v2.sh snapshot-restore ...}
case "$CMD" in
  snapshot-restore)
    BACKUP=${2:?backup device-v2.enc path required}
    TARGET=${3:?v2 data dir required}
    [ -f "$BACKUP" ] || { echo "Backup not found" >&2; exit 1; }
    systemctl is-active --quiet shade-alpha && {
      echo "Stop shade-alpha first: systemctl stop shade-alpha" >&2; exit 1; }
    STAMP=$(date +%Y%m%d-%H%M%S)
    if [ -f "$TARGET/device-v2.enc" ]; then
      cp -a "$TARGET/device-v2.enc" "$TARGET/device-v2.enc.pre-restore-$STAMP"
    fi
    install -m 600 "$BACKUP" "$TARGET/device-v2.enc"
    echo "Restored. Start shade-alpha and check /api/health."
    ;;
  *)
    echo "Unknown command: $CMD" >&2; exit 1 ;;
esac
