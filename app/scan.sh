#!/usr/bin/env bash
#
# Index /scan into the duc database.
#
# Lock: an flock on /tmp/scan.lock. The kernel releases it when the scan's process exits, however
# it exits (an OOM kill included), so a dead scan never blocks the next one. A scan that finds the
# lock held exits 75 (EX_TEMPFAIL) without scanning, so a caller can tell "skipped" from "done".
#
# Sibling-alias symlinks: duc indexes a directory twice when a symlink to it sits beside it in
# the same parent (e.g. data -> storage), which corrupts the totals. duc's --exclude matches
# names, so each such alias is excluded by its own name; an alias cannot share its target's name,
# so the real directory is never dropped. File symlinks and symlinks pointing elsewhere stay.

set -euo pipefail

LOG_FILE="${DUC_LOG_FILE:-/var/log/duc.log}"
LOCK_FILE="${DUC_LOCK_FILE:-/tmp/scan.lock}"
SCAN_ROOT="${DUC_SCAN_ROOT:-/scan}"

exec 9>>"$LOCK_FILE"
if ! flock -n 9; then
    echo "$(date): scan already running; skipping" >> "$LOG_FILE"
    exit 75
fi

started=$(date)

mapfile -t aliases < <(find "$SCAN_ROOT" -type l -xtype d 2>/dev/null | while IFS= read -r l; do
    t=$(readlink -f -- "$l" 2>/dev/null) || continue
    case "$t/" in "$SCAN_ROOT"/*) ;; *) continue ;; esac
    [ "$(dirname -- "$l")" = "$(dirname -- "$t")" ] || continue
    basename -- "$l"
done | sort -u)

args=(index --progress)
for name in "${aliases[@]}"; do args+=(-e "$name"); done
args+=("$SCAN_ROOT")

{
    echo "Start of scan: $started"
    echo "Index started: $(date) (after finding aliases)"
    echo "Excluding sibling-alias symlinks: ${aliases[*]:-none}"
    echo "Command: duc ${args[*]}"
    status=0
    /usr/local/bin/duc "${args[@]}" || status=$?
    echo "End of scan: $(date) (exit code: $status)"
    exit "$status"
} 2>&1 | tee -a "$LOG_FILE"
exit "${PIPESTATUS[0]}"
