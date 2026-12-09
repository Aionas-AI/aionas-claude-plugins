#!/usr/bin/env bash
# aionas-savings hook: update-check (SessionStart, async). Wave 34, lane P1a
# (AIO-1146): the release check behind the band's update marker.
# Once per UTC day it runs the running Claude Code (the binary the self-check
# found from CLAUDE_PID, lib/claude-bin.sh; never `claude` from PATH) with
# `plugin marketplace update aionas`: Claude Code's own git fetch of the public
# marketplace, in a clean environment (HOME, CLAUDE_CONFIG_DIR, a fixed system
# PATH): no alias, nothing about the person. The band then compares local
# files only (lib/update.sh). It updates nothing: only the button does, when
# the person presses it. Never writes settings.json, source, ref or
# autoUpdate (W34-8).
# Claude Code only. Nothing on a computer that is not enrolled. Prints
# nothing, exits 0, never delays the session (async, 120 s cap).
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
aionas_claude_code_only
cat >/dev/null 2>&1 || true
aionas_enroll_has_alias || exit 0
. "$AIONAS_LIB/update.sh" 2>/dev/null || exit 0
aionas_update_check >/dev/null 2>&1 || true
exit 0
