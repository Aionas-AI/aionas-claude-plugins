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

t_main "$@"
