#!/usr/bin/env bash
#
# Index /scan into the duc database.
#
# Lock: /tmp/scan.lock holds the PID of the running scan, created atomically (noclobber). A scan
# is skipped only while that process is alive; a lock left by a killed scan (OOM, container
# restart) is cleared, so scans never stop for good.
#
# Sibling-alias symlinks: duc indexes a directory twice when a symlink to it sits beside it in
# the same parent (e.g. data -> storage), which corrupts the totals. duc's --exclude matches
# names, so each such alias is excluded by its own name; an alias cannot share its target's name,
# so the real directory is never dropped. File symlinks and symlinks pointing elsewhere stay.

set -euo pipefail

LOG_FILE="${DUC_LOG_FILE:-/var/log/duc.log}"
LOCK_FILE="${DUC_LOCK_FILE:-/tmp/scan.lock}"
SCAN_ROOT="${DUC_SCAN_ROOT:-/scan}"

take_lock() { ( set -o noclobber; echo "$$" > "$LOCK_FILE" ) 2>/dev/null; }

if ! take_lock; then
    holder=$(cat "$LOCK_FILE" 2>/dev/null || true)
    if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
        echo "$(date): scan already running (pid $holder); skipping" >> "$LOG_FILE"
        exit 0
    fi
    echo "$(date): clearing stale scan lock (pid ${holder:-unknown} not running)" >> "$LOG_FILE"
    rm -f "$LOCK_FILE"
    take_lock || { echo "$(date): lost the lock race; skipping" >> "$LOG_FILE"; exit 0; }
fi
trap 'rm -f "$LOCK_FILE"' EXIT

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
    echo "Start of scan: $(date)"
    echo "Excluding sibling-alias symlinks: ${aliases[*]:-none}"
    echo "Command: duc ${args[*]}"
    status=0
    /usr/local/bin/duc "${args[@]}" || status=$?
    echo "End of scan: $(date) (exit code: $status)"
    exit "$status"
} 2>&1 | tee -a "$LOG_FILE"
exit "${PIPESTATUS[0]}"
