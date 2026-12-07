#!/usr/bin/env bash
# hooks/cursor-report.sh + lib/cursor.sh: Cursor reports its turns through the
# plugin's own Stop hook (wave 34, lane P4, AIO-1144). Built from the recorded
# payloads in tests/fixtures/cursor/ and tests/fixtures/cursor-w34/; no live
# Cursor was available (W34-14).
. "$(dirname "$0")/../lib/harness.sh"
unset CURSOR_VERSION CLAUDECODE
FIX="$T_REPO/tests/fixtures/cursor-w34"
H="$T_PLUGIN/hooks"
T0=1792490400 # 2026-10-20T10:00:00Z
CSID=00000000-0000-4000-8000-0000000c0001
CGEN=00000000-0000-4000-8000-0000000c0002

# report FILE: run the hook with a recorded payload.
report() { bash "$H/cursor-report.sh" <"$1"; }
POSTS() { local n=0 i; for i in $(seq 1 "$(t_calls)"); do [ "$(t_call "$i" url)" = "https://gw.example.test/otel/cursor/hooks" ] && n=$((n + 1)); done; echo "$n"; }
SP() { echo "$(aionas_savings_dir)/cursor-spool"; }
spooled() { ls "$(SP)" 2>/dev/null | grep -c '\.json$'; }
setup() { t_enroll; export AIONAS_NOW=$T0 FAKE_CURL_STATUS=200; }

EXPECTED='{"event":"stop","session_id":"'$CSID'","conversation_id":"'$CSID'","generation_id":"'$CGEN'","model":"grok-4.7-high","timestamp_unix_nano":1792490400000000000,"input_tokens":35406,"output_tokens":934,"cache_read_tokens":12288,"cache_write_tokens":0,"model_id":"grok-4.7","reasoning_effort":"high","status":"completed","cursor_version":"3.23.23"}'

# --- the body: the reporter's allow-list, and nothing else ------------------------

test_the_recorded_stop_becomes_the_reporters_body() {
  setup
  out=$(report "$FIX/stop.json" 2>&1); t_eq "" "$out" "prints nothing"
  t_eq 1 "$(POSTS)"
  t_eq POST "$(t_call 1 method)"
  t_eq "$EXPECTED" "$(t_call 1 body)"
  t_contains "$(t_call 1 headers)" "Authorization: Bearer $T_ALIAS"
  t_contains "$(t_call 1 headers)" "Content-Type: application/json"
  t_lacks "$(t_call 1 args | tr '\n' ' ')" "$T_ALIAS" "alias on the command line"
  t_lacks "$(t_call 1 body)" "$T_ALIAS"
}

test_no_generation_id_still_reports_without_one() {
  setup
  report "$FIX/stop-no-generation.json"
  t_eq 1 "$(POSTS)"
  t_lacks "$(t_call 1 body)" generation_id
  t_contains "$(t_call 1 body)" "\"conversation_id\":\"$CSID\""
}

test_nothing_of_the_content_leaves_the_computer() {
  setup
  report "$FIX/stop-with-content.json"
  local b; b=$(t_call 1 body)
  t_contains "$b" '"model":"claude-4.5-sonnet"'
  t_contains "$b" '"reasoning_effort":"medium"' "model_params as an object"
  t_contains "$b" '"tool_name":"Shell"' "the tool's name only"
  t_contains "$b" '"cache_read_tokens":0' "a measured zero is kept"
  local w
  for w in PROMPT-TEXT REPLY-TEXT COMMAND-TEXT UNKNOWN-FIELD member@example secret-project agent-transcripts transcript workspace user_email prompt response; do
    t_lacks "$b" "$w" "left the computer"
  done
  t_lacks "$(cat "$(aionas_savings_dir)"/cursor-spool/* 2>/dev/null)" PROMPT-TEXT
}

test_values_that_are_not_plain_tokens_or_numbers_are_left_out() {
  setup
  report "$FIX/stop-hostile.json"
  local b; b=$(t_call 1 body)
  t_eq '{"event":"stop","session_id":"00000000-0000-4000-8000-0000000c0021","model":"grok-4.7-high","timestamp_unix_nano":1792490400000000000,"cursor_version":"3.23.23"}' "$b"
}

test_a_turn_without_a_model_is_not_reported() {
  setup
  report "$FIX/stop-no-model.json"
  t_eq 0 "$(t_calls)"
  t_eq 0 "$(spooled)"
}

test_model_falls_back_to_model_id() {
  setup
  sed '/"model": "grok-4.7-high"/d' "$FIX/stop.json" | bash "$H/cursor-report.sh"
  t_contains "$(t_call 1 body)" '"model":"grok-4.7"'
}

# --- when it runs ------------------------------------------------------------------

test_only_the_stop_event_reports() {
  setup
  bash "$H/cursor-report.sh" <"$T_REPO/tests/fixtures/cursor/session-start.json"
  bash "$H/cursor-report.sh" <"$T_REPO/tests/fixtures/cursor/before-submit-prompt.json"
  t_eq 0 "$(t_calls)"
}

test_claude_code_stop_does_nothing() {
  setup
  printf '%s' '{"session_id":"cc-1","hook_event_name":"Stop","model":"claude-opus","input_tokens":5}' | bash "$H/cursor-report.sh"
  t_eq 0 "$(t_calls)"
  t_eq "" "$(ls "$(aionas_savings_dir)" 2>/dev/null | grep -E 'cursor-(reached|spool)' || true)"
}

test_a_computer_that_is_not_enrolled_sends_nothing() {
  setup; t_unenroll
  report "$FIX/stop.json"
  t_eq 0 "$(t_calls)"
  t_eq "" "$(ls "$(aionas_savings_dir)" 2>/dev/null | grep cursor || true)"
}

test_no_payload_and_garbage_payload_are_harmless() {
  setup
  t_eq "" "$(bash "$H/cursor-report.sh" </dev/null 2>&1)"
  t_eq "" "$(printf 'not json' | bash "$H/cursor-report.sh" 2>&1)"
  t_eq 0 "$(t_calls)"
}

test_works_against_a_gateway_that_lists_no_capability() {
  setup
  # an old gateway: no cached policy at all, the route is the one that exists since wave 24
  t_not aionas_policy_has_capability plugin_rollout
  report "$FIX/stop.json"
  t_eq 1 "$(POSTS)"
}

# --- the marker ---------------------------------------------------------------------

test_the_marker_appears_only_after_a_200() {
  setup
  local m; m="$(aionas_savings_dir)/cursor-reached"
  FAKE_CURL_STATUS=500 report "$FIX/stop.json"; t_not test -e "$m"
  FAKE_CURL_STATUS=000 FAKE_CURL_EXIT=28 report "$FIX/stop.json"; t_not test -e "$m"
  FAKE_CURL_STATUS=401 report "$FIX/stop.json"; t_not test -e "$m"
  FAKE_CURL_STATUS=204 report "$FIX/stop.json"; t_not test -e "$m"
  FAKE_CURL_STATUS=400 report "$FIX/stop.json"; t_not test -e "$m"
  FAKE_CURL_STATUS=200 report "$FIX/stop.json"
  t_ok test -f "$m"
  t_eq 600 "$(t_mode "$m")"
  t_eq "$T0" "$(cat "$m")"
}

test_the_marker_keeps_its_first_time() {
  setup
  report "$FIX/stop.json"
  AIONAS_NOW=$((T0 + 500)) report "$FIX/stop.json"
  t_eq "$T0" "$(cat "$(aionas_savings_dir)/cursor-reached")"
}

# --- the spool ------------------------------------------------------------------------

test_a_refused_report_is_kept_and_sent_with_the_next_turn() {
  setup
  FAKE_CURL_STATUS=503 report "$FIX/stop.json"
  t_eq 1 "$(spooled)"
  t_eq 600 "$(t_mode "$(ls "$(SP)"/*.json | head -1)")"
  t_eq "$EXPECTED" "$(cat "$(SP)"/*.json)" "the kept copy is the metadata body"
  FAKE_CURL_STATUS=200 report "$FIX/stop-no-generation.json"
  t_eq 0 "$(spooled)"
  t_eq 3 "$(POSTS)" "the kept one, then the new one"
  t_eq "$EXPECTED" "$(t_call 2 body)" "oldest first"
  t_lacks "$(t_call 3 body)" generation_id
  t_ok test -f "$(aionas_savings_dir)/cursor-reached"
}

test_a_failing_replay_stops_without_a_second_failing_call() {
  setup
  FAKE_CURL_STATUS=503 report "$FIX/stop.json"
  FAKE_CURL_STATUS=503 report "$FIX/stop-no-generation.json"
  t_eq 2 "$(POSTS)" "the second turn did not send its own after the replay failed"
  t_eq 2 "$(spooled)"
}

test_a_report_the_gateway_can_never_accept_is_dropped_not_kept() {
  setup
  FAKE_CURL_STATUS=400 report "$FIX/stop.json"
  t_eq 0 "$(spooled)"
  t_eq 1 "$(cat "$(aionas_savings_dir)/counters/cursor_dropped")"
  FAKE_CURL_STATUS=413 report "$FIX/stop.json"
  FAKE_CURL_STATUS=422 report "$FIX/stop.json"
  t_eq 0 "$(spooled)"
}

test_a_kept_report_that_is_refused_for_good_is_dropped_on_replay() {
  setup
  FAKE_CURL_STATUS=500 report "$FIX/stop.json"
  FAKE_CURL_STATUS=400 report "$FIX/stop-no-generation.json"
  t_eq 0 "$(spooled)"
}

test_the_spool_keeps_at_most_fifty_and_drops_the_oldest_first() {
  setup
  local i
  export FAKE_CURL_STATUS=503
  for i in $(seq 1 53); do AIONAS_NOW=$((T0 + i)) report "$FIX/stop-no-generation.json"; done
  t_eq 50 "$(spooled)"
  t_ok test -f "$(ls "$(SP)"/*.json | head -1)"
  t_contains "$(ls "$(SP)" | head -1)" "$(printf '%012d' $((T0 + 4)))" "the three oldest went"
  t_eq 3 "$(cat "$(aionas_savings_dir)/counters/cursor_dropped")"
}

test_a_kept_report_is_never_sent_to_another_gateway_or_under_another_key() {
  setup
  FAKE_CURL_STATUS=503 report "$FIX/stop.json"
  t_enroll https://other.example.test
  FAKE_CURL_STATUS=200 report "$FIX/stop-no-generation.json"
  t_eq 1 "$(spooled)" "still waiting for its own gateway"
  local i
  for i in $(seq 1 "$(t_calls)"); do
    [ "$(t_call "$i" url)" = "https://other.example.test/otel/cursor/hooks" ] || continue
    t_lacks "$(t_call "$i" body)" "$CGEN" "another gateway got the old turn"
  done
}

test_at_most_two_kept_reports_are_sent_per_turn() {
  setup
  local i
  for i in 1 2 3 4; do FAKE_CURL_STATUS=503 AIONAS_NOW=$((T0 + i)) report "$FIX/stop.json"; done
  local before; before=$(t_calls)
  FAKE_CURL_STATUS=200 report "$FIX/stop-no-generation.json"
  t_eq 3 $(($(t_calls) - before)) "two replays and this turn's"
  t_eq 2 "$(spooled)"
}

test_the_state_folder_must_be_private() {
  setup
  mkdir -p "$(aionas_savings_dir)"; chmod 777 "$(aionas_savings_dir)"
  report "$FIX/stop.json"
  t_eq 0 "$(t_calls)"
}

# --- what the wrapper did after a turn: the plan collector --------------------------

fake_plan() { # a stand-in for the installed collector: records its arguments
  mkdir -p "$HOME/.aionas/agent/tools"
  printf '#!/bin/bash\necho "$@" >>"%s/plan.args"\n' "$HOME" >"$HOME/.aionas/agent/tools/aionas-plan-usage.sh"
  chmod 755 "$HOME/.aionas/agent/tools/aionas-plan-usage.sh"
}
wait_for() { local i; for i in $(seq 1 50); do [ -s "$1" ] && return 0; sleep 0.1; done; return 1; }

test_the_plan_collector_runs_with_cursor_turn_after_a_turn() {
  setup; fake_plan
  out=$(report "$FIX/stop.json" 2>&1); t_eq "" "$out"
  t_ok wait_for "$HOME/plan.args"
  t_eq "cursor-turn" "$(cat "$HOME/plan.args")"
}

test_the_plan_collector_runs_even_when_the_report_fails() {
  setup; fake_plan
  FAKE_CURL_STATUS=503 report "$FIX/stop.json"
  t_ok wait_for "$HOME/plan.args"
}

test_no_collector_installed_is_fine() {
  setup
  report "$FIX/stop.json"
  t_eq 1 "$(POSTS)"
}

test_a_collector_that_is_a_link_is_not_run() {
  setup
  mkdir -p "$HOME/.aionas/agent/tools"
  printf '#!/bin/bash\necho x >"%s/plan.args"\n' "$HOME" >"$HOME/real.sh"; chmod 755 "$HOME/real.sh"
  ln -s "$HOME/real.sh" "$HOME/.aionas/agent/tools/aionas-plan-usage.sh"
  report "$FIX/stop.json"
  sleep 0.3
  t_not test -e "$HOME/plan.args"
}

test_windows_runs_the_powershell_collector_by_its_fixed_path() {
  setup
  mkdir -p "$HOME/.aionas/agent/tools"
  : >"$HOME/.aionas/agent/tools/aionas-plan-usage.ps1"
  printf '#!/bin/bash\necho "$@" >"%s/ps.args"\n' "$HOME" >"$HOME/fakeps"; chmod 755 "$HOME/fakeps"
  printf '#!/bin/bash\necho MINGW64_NT-10.0\n' >"$HOME/fakeuname"; chmod 755 "$HOME/fakeuname"
  AIONAS_UNAME="$HOME/fakeuname" AIONAS_POWERSHELL="$HOME/fakeps" report "$FIX/stop.json"
  t_ok wait_for "$HOME/ps.args"
  t_eq "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File $HOME/.aionas/agent/tools/aionas-plan-usage.ps1 cursor-turn" "$(cat "$HOME/ps.args")"
}

# --- the wire is listed -----------------------------------------------------------------

test_the_egress_manifest_script_sees_the_one_line_call() {
  local m; m=$(bash "$T_REPO/tests/security/egress-manifest.sh" "$T_REPO")
  t_contains "$m" "http POST /otel/cursor/hooks"
  t_contains "$m" "delegated plugins/aionas-savings/hooks/cursor-report.sh: aionas-plan-usage.sh cursor-turn -> POST /cc-quota/v1/samples"
  t_contains "$m" "file plugins/aionas-savings/lib/cursor.sh"
}

test_no_permission_decision_and_no_output() {
  local f
  for f in "$H/cursor-report.sh" "$H/cursor-wrapper-removal.sh" "$T_PLUGIN/lib/cursor.sh"; do
    t_lacks "$(grep -v '^ *#' "$f")" '"permission"'
    t_lacks "$(grep -v '^ *#' "$f")" 'permissionDecision'
  done
}

t_main "$@"
