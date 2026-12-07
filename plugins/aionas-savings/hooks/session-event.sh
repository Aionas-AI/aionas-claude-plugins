#!/usr/bin/env bash
# aionas-savings hook: session-event (SessionStart and PreCompact, async). Owner: AIO-1147 (wave 34, P3b).
# Tells Aionas that a Claude Code session started, or is about to compact its
# context, so the product can show how sessions begin and how often they
# compact. Claude Code only.
#
# What leaves the computer: the session id, the event name, the start source
# (startup, resume, clear, compact, fork) or the compact trigger (manual,
# auto), the time and the plugin version: the gateway's strict body, nothing
# else. Of the payload only those fields are read; PreCompact's
# custom_instructions, the transcript path and the folder are dropped by the
# filter below and never put in a variable. One try, never retried (the
# gateway ignores a repeat). Prints nothing, exits 0.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
aionas_claude_code_only
aionas_enroll_has_alias || exit 0

flat=$(aionas_json_flatten 2>/dev/null | awk -F '\t' '
  $1 == "session_id" || $1 == "hook_event_name" || $1 == "source" || $1 == "trigger" { print }') || exit 0
[ -n "$flat" ] || exit 0
get() { printf '%s\n' "$flat" | aionas_json_get "$1" 2>/dev/null; }
sid=$(get session_id)
evname=$(get hook_event_name)
src=$(get source)
trg=$(get trigger)
flat=""

case "$sid" in '' | *[!A-Za-z0-9._:-]*) exit 0 ;; esac
[ ${#sid} -le 128 ] || exit 0
case "$evname" in
  SessionStart)
    case "$src" in startup | resume | clear | compact | fork) ;; *) exit 0 ;; esac
    ev=session_start
    extra="\"source\":\"$src\""
    ;;
  PreCompact)
    case "$trg" in manual | auto) ;; *) exit 0 ;; esac
    ev=pre_compact
    extra="\"trigger\":\"$trg\""
    ;;
  *) exit 0 ;;
esac

t=$(aionas_now)
ts=$(date -u -r "$t" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$t" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null) || exit 0
[ -n "$ts" ] || exit 0
pv=$(aionas_plugin_version 2>/dev/null)
pvf=""
case "$pv" in '' | *[!A-Za-z0-9.+-]*) ;; *) [ ${#pv} -le 32 ] && pvf=",\"plugin_version\":\"$pv\"" ;; esac

dir=$(aionas_savings_dir)
aionas_mkdir "$dir" || exit 0
body="$dir/.session-event.$$"
out="$dir/.session-event.out.$$"
printf '{"session_id":"%s","event":"%s",%s,"ts":"%s"%s}' "$sid" "$ev" "$extra" "$ts" "$pvf" >"$body"
if aionas_http POST /enroll/v1/sessions/events "$body" "$out" >/dev/null 2>&1; then
  aionas_health_sent sessions
fi
rm -f "$body" "$out"
exit 0
