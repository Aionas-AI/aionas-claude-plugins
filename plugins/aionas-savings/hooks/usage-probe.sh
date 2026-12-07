#!/usr/bin/env bash
# aionas-savings hook: usage-probe (SessionStart, async). Owner: AIO-892.
# A member who runs Claude Code in Claude Desktop or the VS Code extension never
# renders the status line, so the status-line tap sends no weekly figure. Once
# 4 hours at most, on an enrolled computer, when the tap has stored no weekly
# figure in the last 4 hours, this runs Claude Code's own /usage command as a child
# (claude -p "/usage" --no-session-persistence --output-format json, 20 s, from
# ~/.aionas/agent/state/usage-probe, AIONAS_USAGE_PROBE=1 in its environment)
# and sends the whole text of its result, as it is, as one usage_cmd sample: the
# organization's own gateway reads the figure. The text includes Claude Code's
# "what's contributing" section (folder, skill, sub-agent, MCP and plugin names).
# The child starts every plugin hook again: lib/aionas.sh ends any hook that
# sources it while AIONAS_USAGE_PROBE is set (including this one), so nothing
# runs twice. Not enrolled, no claude binary, an API-key login, an error result
# or a result over 32 KiB: nothing is sent (the too-large case is counted
# locally). Wave 34 (AIO-1134): the probe is the FALLBACK. While the mod
# (hooks/usage.tsx) has posted or confirmed a rate-limit figure in the last
# 4 hours (savings/usage/mod.last) no child is started; the result is recorded
# as a code in health/usage_probe. Prints nothing, always exits 0. Details:
# lib/usage-probe.sh.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
aionas_claude_code_only # Claude Code only: exits 0 at once under Cursor (AIO-1077)
. "$AIONAS_LIB/usage-probe.sh" 2>/dev/null || exit 0
# A shell job that is killed prints a message on stderr; Claude Code ignores
# hook stderr, so drop it here and keep the hook silent.
exec 2>/dev/null
cat >/dev/null 2>&1 || true
aionas_up_run
exit 0
