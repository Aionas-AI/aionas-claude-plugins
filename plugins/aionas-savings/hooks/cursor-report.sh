#!/usr/bin/env bash
# aionas-savings hook: cursor-report (Stop, Cursor only, async). Owner: AIO-1144
# (wave 34, lane P4).
# Cursor's "Third-Party Imports" runs this plugin's Stop hook at the end of every
# agent turn with the turn's counts (tests/fixtures/cursor/stop.json). This hook
# sends that turn to POST /otel/cursor/hooks, in metadata mode and with the same
# allow-list as the one install's reporter (aionas-cursor-hooks-reporter.sh),
# which it ports to bash (lib/cursor.sh): the plugin sees the real HTTP status,
# keeps a report the gateway did not take (at most 50, metadata only) and sends
# it with the next turn. Dedupe is the server's: the same conversation, generation
# and event is one row, so a turn that the old wrapper also reports counts once.
# After the first 200 it creates savings/cursor-reached, which the installer
# reads to stop writing its own wrapper. It also does what that wrapper did after
# a turn: starts the plan collector (cursor-turn, detached).
# Nothing here is switched: reporting through the plugin is on for everyone who
# is enrolled. Under Claude Code the hook exits at once. Prints nothing, exits 0.
#
# What leaves this computer: event, session_id, conversation_id, generation_id,
# model, timestamp_unix_nano, tool_name, input_tokens, output_tokens, cache_read_tokens,
# cache_write_tokens, model_id, reasoning_effort, status, cursor_version. Never
# the prompt, the reply, the e-mail, a folder or file path, or the transcript.
# The plan collector's upload is its own; the line below is what it sends, and
# tests/security/egress-manifest.sh lists it as "delegated".
AIONAS_CURSOR_PLAN_EGRESS='aionas-plan-usage.sh cursor-turn -> POST /cc-quota/v1/samples with the enrollment alias: tool, source, observed_at, plan{vendor_plan_id}, windows[]'
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
[ "$(aionas_client)" = cursor ] || exit 0
. "$AIONAS_LIB/cursor.sh" 2>/dev/null || exit 0
input=${AIONAS_HOOK_INPUT:-}
cat >/dev/null 2>&1
[ -n "$input" ] || exit 0
aionas_cursor_report "$input"
aionas_enroll_has_alias && aionas_cursor_plan_trigger
exit 0
