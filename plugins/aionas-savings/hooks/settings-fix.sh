#!/usr/bin/env bash
# aionas-savings hook: settings-fix (SessionStart, async). Wave 34, lane P3a.
# 1. AIO-1139: keep Aionas's Claude Code settings (telemetry, tool search,
#    status line, effort) as the closed list in security/settings-allowlist.txt
#    says. Written only while the rollout switch settings_fix is on for this
#    person; off, the drift is recorded by key name only and nothing changes.
# 2. AIO-1146: turn the plugin's silent auto-update off (only the autoUpdate
#    key of the aionas marketplace), only while the switch auto_update_off is
#    on and the update button's self-check passes on this computer.
# Both write only through the guarded editor (lib/settings.sh); the changes
# apply from the next session. Claude Code only; nothing on a computer that is
# not enrolled. Prints nothing, exits 0, never delays the session.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
aionas_claude_code_only
cat >/dev/null 2>&1 || true
aionas_enroll_has_alias || exit 0
. "$AIONAS_LIB/settings-fix.sh" 2>/dev/null || exit 0
aionas_mkdir "$(aionas_savings_dir)" || exit 0
aionas_lock_try settings-fix 60 || exit 0
aionas_settings_fix_run >/dev/null 2>&1 || true
aionas_autoupdate_flip_run >/dev/null 2>&1 || true
aionas_lock_release settings-fix
exit 0
