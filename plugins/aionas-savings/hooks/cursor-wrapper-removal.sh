#!/usr/bin/env bash
# aionas-savings hook: cursor-wrapper-removal (SessionStart, Cursor only, async).
# Owner: AIO-1144 (wave 34, lane P4).
# The one install connects Cursor with a hook of its own: an entry in
# ~/.cursor/hooks.json that runs ~/.aionas/agent/cursor-hook.sh (cursor-hook.ps1
# on Windows). Once the plugin reports Cursor's turns itself (hooks/cursor-report.sh),
# that wrapper is only a second hook, so this one removes it, and only when ALL
# of these hold (nothing changes a computer unless its switch says so; W34-15):
#   - the switch cursor_wrapper_removal resolves ON for this person now (the
#     gateway listed plugin_rollout and turned it on, the answer is at most 48
#     hours old; on by default for new organizations, off for organizations that
#     existed at the upgrade until turned on, W34-15);
#   - savings/cursor-reached exists: the gateway answered 200 to a report the
#     plugin sent from Cursor itself. Without it the wrapper stays (fail closed).
# What is removed: our entry in hooks.json (every other hook of the member stays,
# every other byte of the file stays), then the two wrapper scripts, by exact
# name, never a folder. hooks.json is changed through the guarded way of the
# settings editor (backup first, written only if unchanged since read). The
# result is counted locally and named in the health report (items: hooks.json,
# cursor-hook.sh, cursor-hook.ps1). Prints nothing, exits 0.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
[ "$(aionas_client)" = cursor ] || exit 0
cat >/dev/null 2>&1
aionas_policy_rollout_on cursor_wrapper_removal || exit 0
. "$AIONAS_LIB/cursor.sh" 2>/dev/null || exit 0
aionas_cursor_reached || exit 0
aionas_lock_try cursor-wrapper-removal 60 || exit 0
aionas_cursor_wrapper_remove >/dev/null 2>&1
aionas_lock_release cursor-wrapper-removal
exit 0
