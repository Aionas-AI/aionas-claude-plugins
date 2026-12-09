#!/usr/bin/env bash
# aionas-savings hook: inventory-sync (SessionStart, async). Owner: AIO-1141 (wave 34, P3b).
# The one install reported which AI tools are on this computer and how each is
# paid for, once. A tool installed later never showed up. This hook runs the
# same detection (lib/inventory.sh) at most once a UTC day, and posts
# /enroll/v1/inventory only when the list is different from the last one sent
# (for the first run: from the install's own ~/.aionas/agent/inventory.json).
#
# What leaves the computer: tool_id, present, billing_mode, source and
# isMeasurement of each of the twelve tools, plus the collector's release stamp
# when known: exactly the install's body. Never a path, an e-mail, a token, a
# version of a file or a question to the member (billing the files cannot tell
# is sent as "unknown", or as the install's own "declared" answer). Detection
# that fails is counted locally (counters/inventory_detect_failed) and nothing
# is sent: a partial list is never sent as complete. Prints nothing, exits 0.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/inventory.sh" 2>/dev/null || exit 0
cat >/dev/null 2>&1

aionas_enroll_has_alias || exit 0
dir=$(aionas_savings_dir)
aionas_mkdir "$dir" || exit 0
day=$(aionas_day_utc)
[ "$(cat "$dir/inventory.day" 2>/dev/null)" = "$day" ] && exit 0
aionas_lock_try inventory-sync 60 || exit 0

detected=$(aionas_inventory_detect) || {
  aionas_local_count inventory_detect_failed
  aionas_lock_release inventory-sync
  exit 0
}
[ -n "$detected" ] || { aionas_local_count inventory_detect_failed; aionas_lock_release inventory-sync; exit 0; }

inst=$(_inv_canon_from_json "$(_inv_installer_file)")
# What this plugin sent last: its canonical text (never edited by hand; a
# damaged file is read as "nothing sent").
last=""
[ -f "$dir/inventory.tools" ] && [ -f "$dir/inventory.last" ] &&
  last=$(awk -F '|' 'NF == 4' "$dir/inventory.tools" 2>/dev/null)
sfile="$dir/.inventory.streak.$$"
canon=$(aionas_inventory_build "$detected" "$inst" "$last" "$dir/inventory.absent" "$sfile")
streak=$(cat "$sfile" 2>/dev/null)
rm -f "$sfile"
[ -n "$canon" ] || { aionas_local_count inventory_detect_failed; aionas_lock_release inventory-sync; exit 0; }

# Compare with the last list sent, else with the install's.
prev=${last:-$inst}
if [ -n "$prev" ] && [ "$(_inv_hash "$canon")" = "$(_inv_hash "$prev")" ]; then
  printf '%s\n' "$streak" | aionas_write_atomic "$dir/inventory.absent"
  printf '%s\n' "$day" | aionas_write_atomic "$dir/inventory.day"
  aionas_lock_release inventory-sync
  exit 0
fi

collector=$(awk -F '\t' 'NR == 1 { print $2; exit }' "$dir/health/component.collector" 2>/dev/null)
[ "$collector" = - ] && collector=""
body="$dir/.inventory.$$"
out="$dir/.inventory.out.$$"
aionas_inventory_body "$canon" "$collector" >"$body"
if aionas_http POST /enroll/v1/inventory "$body" "$out" >/dev/null 2>&1; then
  printf '%s\n' "$canon" | aionas_write_atomic "$dir/inventory.tools"
  _inv_hash "$canon" | aionas_write_atomic "$dir/inventory.last"
  printf '%s\n' "$streak" | aionas_write_atomic "$dir/inventory.absent"
  printf '%s\n' "$day" | aionas_write_atomic "$dir/inventory.day"
  aionas_health_sent inventory
fi
rm -f "$body" "$out"
aionas_lock_release inventory-sync
exit 0
