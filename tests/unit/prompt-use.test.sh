#!/usr/bin/env bash
# commands/aionas-prompt-use.sh: an Optimize press (AIO-1169, wave 34.1). One
# POST /enroll/v1/savings/prompts/{prompt_id}/use with exactly
# {event_uid, version, surface, plugin_version} and the enrollment alias; the
# answer {prompt_id, version, text, recorded} is printed after "ok". The
# gateway is faked (tests/lib/fake-curl.sh); its text is fake test text.
. "$(dirname "$0")/../lib/harness.sh"
FIX="$T_REPO/tests/fixtures"
T0=1796724000 # 2026-12-08T10:00:00Z
USE="$T_PLUGIN/commands/aionas-prompt-use.sh"
UID1=0b7e2a54-3c1d-4f7e-9a8b-1c2d3e4f5a6b

policy() {
  t_enroll
  export AIONAS_NOW=$T0 FAKE_CURL_STATUS=200 FAKE_CURL_BODY="${1:-$FIX/policy-prompts.json}"
  t_rc 0 aionas_policy_sync
  unset FAKE_CURL_BODY
  FAKE_CURL_LOG=$(mktemp -d "$T_ROOT/curl.XXXXXX"); export FAKE_CURL_LOG
}

answer() { # PROMPT_ID [TEXT]: what the fake gateway answers
  printf '{"prompt_id":"%s","version":"3","text":"%s","recorded":true}\n' "$1" "${2-FAKE-GATEWAY-TEXT-1169 line one\\nline two}" >"$HOME/answer.json"
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$HOME/answer.json"
}

use() { bash "$USE" "$@"; }

test_one_post_with_exactly_the_four_fields() {
  policy
  answer start_context.analyze
  local out; out=$(use start_context.analyze desktop "$UID1")
  t_eq 0 $?
  t_eq 1 "$(t_calls)"
  t_eq POST "$(t_call 1 method)"
  t_eq https://gw.example.test/enroll/v1/savings/prompts/start_context.analyze/use "$(t_call 1 url)"
  t_contains "$(t_call 1 headers)" "Authorization: Bearer $T_ALIAS"
  t_lacks "$(t_call 1 args | tr '\n' ' ')" "$T_ALIAS" "alias on the command line"
  t_eq "{\"event_uid\":\"$UID1\",\"version\":\"3\",\"surface\":\"desktop\",\"plugin_version\":\"$(aionas_plugin_version)\"}" "$(t_call 1 body)"
  # exactly four keys, nothing about the folder, a file, the chat or a prompt
  t_eq "event_uid plugin_version surface version" "$(aionas_json_flatten "$FAKE_CURL_LOG/1/body" | awk -F '\t' '$1 != "" { print $1 }' | sort | tr '\n' ' ' | sed 's/ $//')"
  t_eq ok "$(printf '%s\n' "$out" | sed -n 1p)"
  t_contains "$(printf '%s\n' "$out" | sed -n 2p)" '"text":"FAKE-GATEWAY-TEXT-1169 line one\nline two"'
  t_eq "" "$(ls -A "$(aionas_savings_dir)" | grep '^\.prompt\.\|^\.auth' || true)" "a body, an answer or a header file left behind"
}

test_a_numeric_version_is_sent_as_a_number_and_the_surface_as_given() {
  policy
  answer methods.optimize
  t_rc 0 use methods.optimize terminal "$UID1" >/dev/null
  t_contains "$(t_call 1 body)" '"version":2,"surface":"terminal"'
}

test_unavailable_without_capability_entry_gateway_or_alias_and_no_call() {
  policy "$FIX/policy-w34.json"
  t_eq unavailable "$(use start_context.analyze desktop "$UID1")"
  t_rc 3 use start_context.analyze desktop "$UID1" >/dev/null
  policy
  t_rc 3 use methods.second desktop "$UID1" >/dev/null # not in the policy answer
  rm -f "$HOME/.aionas/agent/enrollment.json"
  t_rc 3 use start_context.analyze desktop "$UID1" >/dev/null
  policy
  t_unenroll
  t_rc 3 use start_context.analyze desktop "$UID1" >/dev/null
  t_eq 0 "$(t_calls)" "nothing sent"
}

test_a_failed_post_prints_the_status_and_no_text() {
  policy
  answer start_context.analyze
  export FAKE_CURL_STATUS=503
  local out; out=$(use start_context.analyze desktop "$UID1")
  t_eq 1 $?
  t_eq "$(printf 'error\t503')" "$out"
  unset FAKE_CURL_STATUS
  export FAKE_CURL_EXIT=28
  t_eq "$(printf 'error\t000')" "$(use start_context.analyze desktop "$UID1")"
}

test_an_answer_for_another_prompt_or_without_text_is_an_error() {
  policy
  answer other.prompt
  t_eq "$(printf 'error\t200')" "$(use start_context.analyze desktop "$UID1")"
  answer start_context.analyze ""
  t_eq "$(printf 'error\t200')" "$(use start_context.analyze desktop "$UID1")"
}

test_bad_arguments_are_refused_before_any_call() {
  policy
  t_rc 2 use start_context.analyze vscode "$UID1" >/dev/null
  t_rc 2 use start_context.analyze desktop short >/dev/null
  t_rc 2 use start_context.analyze desktop "bad uid with spaces" >/dev/null
  t_rc 2 use start_context.analyze desktop "$(printf 'a%.0s' $(seq 1 65))" >/dev/null
  t_rc 2 use ../etc desktop "$UID1" >/dev/null
  t_rc 2 use start_context.analyze desktop >/dev/null
  t_eq 0 "$(t_calls)"
}

test_the_same_event_uid_is_sent_again_on_a_retry() {
  policy
  answer start_context.analyze
  export FAKE_CURL_STATUS=503
  use start_context.analyze desktop "$UID1" >/dev/null
  export FAKE_CURL_STATUS=200
  use start_context.analyze desktop "$UID1" >/dev/null
  t_eq "$(t_call 1 body)" "$(t_call 2 body)"
}

t_main "$@"
