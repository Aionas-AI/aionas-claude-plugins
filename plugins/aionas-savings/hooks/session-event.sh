#!/usr/bin/env bash
# aionas-savings hook: session-event (SessionStart, PreCompact, SessionEnd,
# UserPromptSubmit and PreToolUse on the Agent tool, async). Owner: AIO-1147
# (wave 34, P3b); the last three are the gateway's wave-34.2 fields (W342-21).
# Tells Aionas that a Claude Code session started, or is about to compact its
# context, so the product can show how sessions begin and how often they
# compact. Only to a gateway whose policy lists session_events_v2, also: that a
# session ended (with Claude Code's own reason word), that it was opened from
# this plugin's handoff doc (the earlier session's id), and that it started a
# sub-agent (built-in or custom; whether a model was passed, and which). Claude
# Code only.
#
# What leaves the computer: the session id, the event name, one of the fields
# above (or the start source / compact trigger), the time and the plugin
# version: the gateway's body, nothing else. The payload holds more (a prompt,
# the sub-agent's task, custom_instructions, paths): the filter below keeps
# only the named fields, and of a prompt only the earlier session's id, when
# the prompt is the handoff's own starting prompt and that doc is on this
# computer. A custom sub-agent's name is never sent. One try, never retried
# (the gateway ignores a repeat). Prints nothing, exits 0.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
aionas_claude_code_only
aionas_enroll_has_alias || exit 0

# aionas_handoff_prompt (hooks/handoff-wake.sh) around the parent's id.
flat=$(aionas_json_flatten 2>/dev/null | awk -F '\t' '
  BEGIN {
    lead = "Continue the work described in the handoff document "
    tail = ".md. Read it fully first, then continue from where it stops"
    re = "handoff-[A-Za-z0-9._:-]+[.]md[.] Read it fully first, then continue from where it stops"
  }
  $1 == "session_id" || $1 == "hook_event_name" || $1 == "source" || $1 == "trigger" ||
    $1 == "reason" || $1 == "tool_name" || $1 == "tool_input.subagent_type" || $1 == "tool_input.model" { print }
  $1 == "prompt" && index($3, lead) == 1 && match($3, re) {
    print "parent\ts\t" substr($3, RSTART + 8, RLENGTH - 8 - length(tail))
  }') || exit 0
[ -n "$flat" ] || exit 0
get() { printf '%s\n' "$flat" | aionas_json_get "$1" 2>/dev/null; }
sid=$(get session_id)
evname=$(get hook_event_name)

case "$sid" in '' | *[!A-Za-z0-9._:-]*) exit 0 ;; esac
[ ${#sid} -le 128 ] || exit 0
# The wave-34.2 events: an older gateway is sent nothing new.
case "$evname" in
  SessionEnd | UserPromptSubmit | PreToolUse) aionas_policy_has_capability session_events_v2 || exit 0 ;;
esac
frac=""
case "$evname" in
  SessionStart)
    src=$(get source)
    case "$src" in startup | resume | clear | compact | fork) ;; *) exit 0 ;; esac
    ev=session_start
    extra=",\"source\":\"$src\""
    ;;
  PreCompact)
    trg=$(get trigger)
    case "$trg" in manual | auto) ;; *) exit 0 ;; esac
    ev=pre_compact
    extra=",\"trigger\":\"$trg\""
    ;;
  SessionEnd)
    ev=session_end
    why=$(get reason)
    extra=""
    case "$why" in '' | *[!a-z0-9_]*) ;; *) [ ${#why} -le 32 ] && extra=",\"reason\":\"$why\"" ;; esac
    ;;
  UserPromptSubmit)
    parent=$(get parent)
    [ -n "$parent" ] && [ "$parent" != "$sid" ] && [ ${#parent} -le 128 ] || exit 0
    [ -s "$(aionas_savings_dir)/handoff/handoff-$parent.md" ] || exit 0
    ev=handoff
    extra=",\"handoff_parent\":\"$parent\""
    ;;
  PreToolUse)
    case "$(get tool_name)" in Agent | Task) ;; *) exit 0 ;; esac
    ev=agent_spawn
    # Claude Code 2.1.330's built-in agent types (none named = general-purpose);
    # any other name is one the person, a project or a plugin defined.
    case "$(get tool_input.subagent_type)" in
      '' | general-purpose | Explore | Plan | claude | claude-code-guide | statusline-setup | web-fetch | \
        worker | fork | workflow-subagent | comment-thread-analyst) kind=builtin ;;
      *) kind=custom ;;
    esac
    model=$(get tool_input.model)
    if [ -n "$model" ]; then extra=",\"agent_kind\":\"$kind\",\"agent_model_passed\":true"; else extra=",\"agent_kind\":\"$kind\",\"agent_model_passed\":false"; fi
    case "$model" in '' | *[!A-Za-z0-9._:@/\[\]+-]*) ;; *) [ ${#model} -le 128 ] && extra="$extra,\"agent_model\":\"$model\"" ;; esac
    # Sub-agents start in parallel and the gateway keeps one event per session,
    # name and millisecond: a random one keeps them apart.
    frac=$(printf '.%03d' $((RANDOM % 1000)))
    ;;
  *) exit 0 ;;
esac
flat=""

t=$(aionas_now)
ts=$(date -u -r "$t" +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -u -d "@$t" +%Y-%m-%dT%H:%M:%S 2>/dev/null) || exit 0
[ -n "$ts" ] || exit 0
pv=$(aionas_plugin_version 2>/dev/null)
pvf=""
case "$pv" in '' | *[!A-Za-z0-9.+-]*) ;; *) [ ${#pv} -le 32 ] && pvf=",\"plugin_version\":\"$pv\"" ;; esac

dir=$(aionas_savings_dir)
aionas_mkdir "$dir" || exit 0
body="$dir/.session-event.$$"
out="$dir/.session-event.out.$$"
printf '{"session_id":"%s","event":"%s"%s,"ts":"%s%sZ"%s}' "$sid" "$ev" "$extra" "$ts" "$frac" "$pvf" >"$body"
send() {
  if aionas_http POST /enroll/v1/sessions/events "$body" "$out" >/dev/null 2>&1; then
    aionas_health_sent sessions
  fi
  rm -f "$body" "$out"
}
# At the end of a session Claude Code is on its way out: the send goes on by
# itself so the exit neither waits for it nor takes it down.
if [ "$ev" = session_end ]; then
  (trap '' HUP INT TERM; send) </dev/null >/dev/null 2>&1 &
else
  send
fi
exit 0
