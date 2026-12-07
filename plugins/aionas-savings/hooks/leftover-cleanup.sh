#!/usr/bin/env bash
# aionas-savings hook: leftover-cleanup (SessionStart, async). AIO-1143 (wave 34).
# Removes what an earlier Aionas install left behind (the closed list and the
# per-item markers are in lib/leftovers.sh), but ONLY when the rollout switch
# leftover_cleanup is on for this person now (W34-15: the person's switch from
# the last good policy answer, at most 48 hours old, else off; on by default for
# new organizations, off for organizations that existed at the upgrade). With the switch
# off it removes nothing and writes down, by name only, what it WOULD remove.
# Every removal is one named file or one empty folder, never a recursive delete.
# What it did is in health/rollout.leftover_cleanup: state on | off_by_rollout |
# failed, items = names of what was removed (or would be). Never touches
# apiKeyHelper, ANTHROPIC_BASE_URL or a marketplace entry (aionas_settings_edit
# refuses them in code). Claude Code only. Prints nothing, exits 0.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/script-refresh.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/os-arch.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/leftovers.sh" 2>/dev/null || exit 0
aionas_claude_code_only
cat >/dev/null 2>&1 || true

aionas_enroll_has_alias || exit 0
dir=$(aionas_savings_dir)
aionas_mkdir "$dir" || exit 0
aionas_lock_try leftover-cleanup 120 || exit 0
trap 'aionas_lock_release leftover-cleanup' EXIT
trap 'exit 0' HUP INT TERM

if aionas_policy_rollout_on leftover_cleanup; then
  found=$(aionas_leftovers_run remove)
  rc=$?
  items=$(printf '%s\n' "$found" | paste -sd, -)
  if [ "$rc" -ne 0 ]; then
    aionas_health_set rollout.leftover_cleanup failed - "$(aionas_now)" remove_failed "$items" >/dev/null 2>&1 || true
  elif [ -n "$items" ]; then
    aionas_health_set rollout.leftover_cleanup on - "$(aionas_now)" - "$items" >/dev/null 2>&1 || true
  fi
else
  found=$(aionas_leftovers_run list)
  items=$(printf '%s\n' "$found" | paste -sd, -)
  aionas_health_set rollout.leftover_cleanup off_by_rollout - 0 - "$items" >/dev/null 2>&1 || true
fi
exit 0
