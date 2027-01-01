#!/usr/bin/env bash
# hooks/session-event.sh: SessionStart and PreCompact posted with the gateway's
# strict body (AIO-1147 events poster, wave 34 P3b).
. "$(dirname "$0")/../lib/harness.sh"

HOOK="$T_PLUGIN/hooks/session-event.sh"
FIX="$T_REPO/tests/fixtures/inventory"
T0=1792490400
SID=2c9d7b1e-5a4f-4e3d-9c8b-1a2b3c4d5e6f
setup() { t_enroll; export AIONAS_NOW=$T0; mkdir -p "$(aionas_savings_dir)"; PV=$(aionas_plugin_version); }
run() { bash "$HOOK" <"$FIX/$1.json"; }
body() { t_call "${1:-1}" body; }

test_every_start_source_is_sent_with_exactly_the_pinned_body() {
  setup
  local s n=0
  for s in startup resume clear compact fork; do
    n=$((n + 1))
    local out; out=$(run "session-start-$s"); t_eq "" "$out" "prints nothing"
    t_eq "$n" "$(t_calls)"
    t_eq POST "$(t_call "$n" method)"
    t_eq https://gw.example.test/enroll/v1/sessions/events "$(t_call "$n" url)"
    t_eq "{\"session_id\":\"$SID\",\"event\":\"session_start\",\"source\":\"$s\",\"ts\":\"2026-10-20T10:00:00Z\",\"plugin_version\":\"$PV\"}" "$(body "$n")"
  done
}

test_pre_compact_sends_the_trigger_and_never_the_instructions() {
  setup
  run pre-compact-auto; run pre-compact-manual
  t_eq "{\"session_id\":\"$SID\",\"event\":\"pre_compact\",\"trigger\":\"auto\",\"ts\":\"2026-10-20T10:00:00Z\",\"plugin_version\":\"$PV\"}" "$(body 1)"
  t_contains "$(body 2)" '"trigger":"manual"'
  t_lacks "$(body 1)$(body 2)" CANARY
  t_lacks "$(cat "$FAKE_CURL_LOG"/*/args "$FAKE_CURL_LOG"/*/headers)" CANARY
}

test_a_value_outside_the_closed_sets_sends_nothing() {
  setup
  printf '{"session_id":"%s","hook_event_name":"SessionStart","source":"other"}' "$SID" | bash "$HOOK"
  printf '{"session_id":"%s","hook_event_name":"SessionStart"}' "$SID" | bash "$HOOK"
  printf '{"session_id":"%s","hook_event_name":"PreCompact","trigger":"sometimes"}' "$SID" | bash "$HOOK"
  printf '{"session_id":"a b","hook_event_name":"SessionStart","source":"startup"}' | bash "$HOOK"
  printf '{"hook_event_name":"SessionStart","source":"startup"}' | bash "$HOOK"
  printf '{"session_id":"%s","hook_event_name":"Stop"}' "$SID" | bash "$HOOK"
  printf 'not json' | bash "$HOOK"
  t_eq 0 "$(t_calls)"
}

test_one_try_no_retry_never_blocks_exit_0_even_when_the_gateway_fails() {
  setup
  FAKE_CURL_STATUS=503 t_rc 0 run session-start-startup
  t_eq 1 "$(t_calls)"
  FAKE_CURL_EXIT=28 t_rc 0 run pre-compact-auto
  t_eq 2 "$(t_calls)"
  t_eq "" "$(ls "$(aionas_savings_dir)" | grep session-event)" "no temp body is left behind"
}

test_not_enrolled_and_cursor_send_nothing() {
  setup; t_unenroll; run session-start-startup; t_eq 0 "$(t_calls)"
  t_enroll
  printf '{"session_id":"%s","hook_event_name":"sessionStart","cursor_version":"1.7.2","source":"startup"}' "$SID" | bash "$HOOK"
  t_eq 0 "$(t_calls)" "Claude Code only"
}

test_a_long_session_id_and_a_probe_child_send_nothing() {
  setup
  printf '{"session_id":"%s","hook_event_name":"SessionStart","source":"startup"}' "$(printf 'a%.0s' $(seq 1 129))" | bash "$HOOK"
  AIONAS_USAGE_PROBE=1 run session-start-startup
  t_eq 0 "$(t_calls)"
}

test_a_sent_event_is_recorded_for_the_health_report_and_needs_no_capability() {
  setup; rm -f "$(aionas_savings_dir)/policy.cache"
  run session-start-resume
  t_eq 1 "$(t_calls)"
  t_ok test -f "$(aionas_savings_dir)/health/last_sent.sessions"
}

# --- wave 34.2 (W342-21): only to a gateway that lists session_events_v2 -----

v2() { printf 'V\t1\nF\t%s\nC\tsession_events_v2\n' "$T0" >"$(aionas_savings_dir)/policy.cache"; }
end() { printf '{"session_id":"%s","hook_event_name":"SessionEnd","transcript_path":"/CANARY","cwd":"/CANARY","reason":"%s"}' "$SID" "$1" | bash "$HOOK"; }
# spawn TOOL_INPUT_JSON
spawn() { printf '{"session_id":"%s","hook_event_name":"PreToolUse","cwd":"/CANARY","tool_name":"Agent","tool_input":%s}' "$SID" "$1" | bash "$HOOK"; }
# ask PROMPT: a UserPromptSubmit
ask() { printf '{"session_id":"%s","hook_event_name":"UserPromptSubmit","cwd":"/CANARY","prompt":"%s"}' "$SID" "$1" | bash "$HOOK"; }
# the SessionEnd send goes on after the hook returns
wait_calls() { local i; for i in $(seq 1 50); do [ "$(t_calls)" -ge "$1" ] && break; sleep 0.1; done; sleep 0.2; }
handoff_doc() {
  mkdir -p "$(aionas_savings_dir)/handoff"
  echo doc >"$(aionas_savings_dir)/handoff/handoff-$1.md"
}
start_prompt() { printf 'Continue the work described in the handoff document %s/handoff/handoff-%s.md. Read it fully first, then continue from where it stops and ask me if anything in it is unclear.' "$(aionas_savings_dir)" "$1"; }

test_an_older_gateway_gets_no_new_event_and_the_same_bodies() {
  setup; handoff_doc parent-1
  end clear; spawn '{"subagent_type":"Explore","prompt":"CANARY"}'; ask "$(start_prompt parent-1)"
  sleep 0.5
  t_eq 0 "$(t_calls)"
  run session-start-startup
  t_eq "{\"session_id\":\"$SID\",\"event\":\"session_start\",\"source\":\"startup\",\"ts\":\"2026-10-20T10:00:00Z\",\"plugin_version\":\"$PV\"}" "$(body 1)"
}

test_session_end_sends_the_reason() {
  setup; v2
  end prompt_input_exit
  wait_calls 1
  t_eq "{\"session_id\":\"$SID\",\"event\":\"session_end\",\"reason\":\"prompt_input_exit\",\"ts\":\"2026-10-20T10:00:00Z\",\"plugin_version\":\"$PV\"}" "$(body 1)"
  end 'Not A Token'
  wait_calls 2
  t_eq "{\"session_id\":\"$SID\",\"event\":\"session_end\",\"ts\":\"2026-10-20T10:00:00Z\",\"plugin_version\":\"$PV\"}" "$(body 2)"
}

test_a_session_opened_from_the_handoff_doc_names_its_parent() {
  setup; v2; handoff_doc parent-1
  ask "$(start_prompt parent-1)"
  t_eq 1 "$(t_calls)"
  t_eq "{\"session_id\":\"$SID\",\"event\":\"handoff\",\"handoff_parent\":\"parent-1\",\"ts\":\"2026-10-20T10:00:00Z\",\"plugin_version\":\"$PV\"}" "$(body 1)"
}

test_the_prompt_is_the_one_the_handoff_writes() {
  setup; v2; handoff_doc parent-1
  . "$T_PLUGIN/hooks/handoff-wake.sh"
  ask "$(aionas_handoff_start_prompt parent-1)"
  t_eq 1 "$(t_calls)"
  t_contains "$(body 1)" '"handoff_parent":"parent-1"'
}

test_any_other_prompt_sends_nothing() {
  setup; v2; handoff_doc parent-1; handoff_doc "$SID"
  ask 'CANARY fix the bug'
  ask 'line one\nCANARY line two'
  ask "please $(start_prompt parent-1)"
  ask "$(start_prompt no-such-doc)"
  ask "$(start_prompt "$SID")"
  t_eq 0 "$(t_calls)"
}

test_an_agent_start_sends_its_kind_and_model_only() {
  setup; v2
  spawn '{"description":"CANARY","prompt":"CANARY \"x\"\nCANARY","subagent_type":"Explore","model":"haiku"}'
  spawn '{"prompt":"CANARY"}'
  spawn '{"subagent_type":"CANARY-reviewer","prompt":"CANARY"}'
  spawn '{"subagent_type":"my-plugin:CANARY","model":"CANARY free text"}'
  t_eq 4 "$(t_calls)"
  local i
  for i in 1 2 3 4; do
    t_lacks "$(body $i)" CANARY
    printf '%s' "$(body $i)" | grep -Eq "^\{\"session_id\":\"$SID\",\"event\":\"agent_spawn\",\"agent_kind\":\"(builtin|custom)\",\"agent_model_passed\":(true|false)(,\"agent_model\":\"haiku\")?,\"ts\":\"2026-10-20T10:00:00\.[0-9]{3}Z\",\"plugin_version\":\"$PV\"\}$" || t_fail "body $i: $(body $i)"
  done
  t_contains "$(body 1)" '"agent_kind":"builtin","agent_model_passed":true,"agent_model":"haiku"'
  t_contains "$(body 2)" '"agent_kind":"builtin","agent_model_passed":false,"ts"'
  t_contains "$(body 3)" '"agent_kind":"custom","agent_model_passed":false,"ts"'
  t_contains "$(body 4)" '"agent_kind":"custom","agent_model_passed":true,"ts"'
}

test_another_tool_and_cursor_send_nothing_new() {
  setup; v2
  printf '{"session_id":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"CANARY"}}' "$SID" | bash "$HOOK"
  printf '{"session_id":"%s","hook_event_name":"sessionEnd","cursor_version":"1.7.2","reason":"clear"}' "$SID" | bash "$HOOK"
  sleep 0.3
  t_eq 0 "$(t_calls)"
}

t_main "$@"
