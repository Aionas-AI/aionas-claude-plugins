#!/usr/bin/env bash
# aionas-savings hook: health-report (SessionStart, async). Wave 34, foundation
# F (AIO-1142, AIO-1146 point 2).
# 1. The update button's self-check: the running Claude Code is found from
#    CLAUDE_PID (never PATH) and `--version` must exit 0 within 5 s
#    (lib/claude-bin.sh). The result (savings/update/selfcheck) decides
#    whether the band shows the update button and whether auto-update may
#    ever be turned off on this computer (W34-2). Local only.
# 2. The health report (lib/health.sh): names, versions, result codes and
#    times only, sent to POST /enroll/v1/health only when the gateway lists
#    health_report, at most once a UTC day plus once after a change.
# Claude Code only (Cursor has no CLAUDE_PID). Nothing on a computer that is
# not enrolled. Prints nothing, exits 0, never delays the session.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
aionas_claude_code_only
cat >/dev/null 2>&1 || true
aionas_enroll_has_alias || exit 0
aionas_claude_bin_check >/dev/null 2>&1 || true
aionas_health_report >/dev/null 2>&1 || true
exit 0
