#! /bin/sh
#
# Index /scan into the duc database.
#
# Concurrency guard (PID-based): /tmp/scan_in_progress holds the PID of the
# running scan. We skip only if that PID is still alive. A stale lock left by a
# killed scan (OOM / container restart) is detected and cleared, so scans
# recover automatically instead of silently skipping forever.
#
# Symlink handling: duc 1.4.4 corrupts its index when a scanned directory
# contains a symlink whose target is also indexed (e.g. media ->
# Media Library, or data -> storage). duc has no flag to skip symlinks, so
# we discover every symlink whose target resolves back inside the scan root and
# pass each one as a --exclude (matched by name). This auto-covers existing and
# future aliases without hand-maintaining an exclude list.

LOCK=/tmp/scan_in_progress
LOG=/var/log/duc.log
SCAN_ROOT=/scan

# --- concurrency guard ------------------------------------------------------
if [ -f "$LOCK" ]; then
    oldpid=$(cat "$LOCK" 2>/dev/null)
    if [ -n "$oldpid" ] && kill -0 "$oldpid" 2>/dev/null; then
        echo "$(date): scan already running (pid $oldpid); skipping" >> "$LOG"
        exit 0
    fi
    echo "$(date): clearing stale scan lock (pid ${oldpid:-unknown} not running)" >> "$LOG"
    rm -f "$LOCK"
fi
echo $$ > "$LOCK"
trap 'rm -f "$LOCK"' EXIT INT TERM

# --- discover sibling directory-alias symlinks to exclude -------------------
# duc 1.4.4 corrupts its index when a large directory subtree is reachable both
# directly and via a symlink alias sitting beside it (the tree gets indexed
# twice). Examples here: data -> storage, media -> Media Library.
# We target exactly that pattern: a symlink whose target is a DIRECTORY in the
# symlink's own parent (a "sibling alias"). Because a sibling alias cannot share
# its target's name, excluding it by name (duc's --exclude is name-based) drops
# only the alias, never the real directory.
#
# This deliberately does NOT exclude:
#   * file symlinks (thousands of media-metadata links) -- harmless, index is fine.
#   * same-name symlinks pointing elsewhere (e.g. config, certs) -- a
#     real directory shares the name, so a name-exclude would wrongly drop it.
# -type l -xtype d selects symlinks-to-directories without a readlink per link.
links=$(find "$SCAN_ROOT" -type l -xtype d 2>/dev/null | while IFS= read -r l; do
    t=$(readlink -f -- "$l" 2>/dev/null) || continue
    case "$t/" in "$SCAN_ROOT"/*) ;; *) continue ;; esac
    [ "$(dirname -- "$l")" = "$(dirname -- "$t")" ] || continue
    basename -- "$l"
done | sort -u)

set -- index --progress
oldifs=$IFS
IFS='
'
for name in $links; do
    set -- "$@" -e "$name"
done
IFS=$oldifs
set -- "$@" "$SCAN_ROOT"

# --- run the scan -----------------------------------------------------------
{
    echo "Start of scan: $(date)"
    echo "Excluding self-referential symlinks: $(echo "$links" | tr '\n' ' ')"
    echo "Command: duc $*"
} > "$LOG"
/usr/local/bin/duc "$@" >> "$LOG" 2>&1
echo "End of scan: $(date)" >> "$LOG"
