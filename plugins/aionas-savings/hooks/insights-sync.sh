#!/usr/bin/env bash
# aionas-savings hook: insights-sync.sh (SessionStart, async). Owner: AIO-1147
# (plugin half, wave 34). Fetches the person's recommendations from the
# gateway into the local cache (lib/insights.sh): only when the last good
# policy lists savings_insights, at most once an hour, one try in 3 s / 5 s.
# The side panel draws from that cache, never from the network.
# Claude Code only (the panel is Claude Code's). Prints nothing, exits 0,
# never blocks or delays the session.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/insights-cooldown.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/insights.sh" 2>/dev/null || exit 0
aionas_claude_code_only
aionas_insights_sync >/dev/null 2>&1
exit 0
