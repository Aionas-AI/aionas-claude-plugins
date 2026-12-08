#!/usr/bin/env bash
# commands/aionas-support-note.sh: "Send a note to support" from the side
# panel (AIO-1150, W34-10, W34-12). POST /enroll/v1/support/issues, only to a
# gateway that lists support_note; the note plus the listed system data and
# nothing else; numbers null when unknown (never 0); the reference number is
# shown; the note is never left on disk.
. "$(dirname "$0")/../lib/harness.sh"
FIX="$T_REPO/tests/fixtures"
T0=1796724000 # 2026-12-08T10:00:00Z
NOTE_SH="$T_PLUGIN/commands/aionas-support-note.sh"

policy() {
  t_enroll
  export AIONAS_NOW=${AIONAS_NOW:-$T0} FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$1"
  t_rc 0 aionas_policy_sync
  unset FAKE_CURL_BODY
  FAKE_CURL_LOG=$(mktemp -d "$T_ROOT/curl.XXXXXX"); export FAKE_CURL_LOG
}

answer() { # STATUS [BODY]
  local f; f=$(mktemp "$T_ROOT/ans.XXXXXX")
  printf '%s' "${2:-}" >"$f"
  export FAKE_CURL_STATUS=$1 FAKE_CURL_BODY=$f
}

send() { AIONAS_SESSION_ID=sess-1 AIONAS_SUPPORT_NOTE="$1" bash "$NOTE_SH" send "${2:-desktop}" "${3:-claude_subscription}" "${4:-observe_only}" "${5:-211000}"; }
get() { aionas_json_flatten <<<"$1" | aionas_json_get "$2"; }
typ() { aionas_json_flatten <<<"$1" | aionas_json_type "$2"; }
keys() { # the top-level keys of a path, sorted
  aionas_json_flatten <<<"$1" | awk -F '\t' -v p="$2" 'index($1, p ".") == 1 { k = substr($1, length(p) + 2); sub(/\..*/, "", k); print k }' | sort -u | tr '\n' ' '
}

test_no_call_without_the_capability() {
  policy "$FIX/policy.json"
  local out; out=$(send "it broke")
  t_eq 3 $?
  t_eq unavailable "$out"
  t_eq 0 "$(t_calls)"
  t_unenroll
  out=$(send "it broke")
  t_eq 3 $?
  t_eq 0 "$(t_calls)"
}

test_posts_note_and_exactly_the_listed_metadata() {
  policy "$FIX/policy-w34.json"
  answer 201 '{"reference":"123","acknowledgement":"queued"}'
  local out; out=$(send "The band shows nothing since this morning.")
  t_eq 0 $?
  t_eq "sent	123" "$out"
  t_eq 1 "$(t_calls)"
  t_eq POST "$(t_call 1 method)"
  t_eq https://gw.example.test/enroll/v1/support/issues "$(t_call 1 url)"
  t_contains "$(t_call 1 headers)" "Authorization: Bearer $T_ALIAS"
  local b; b=$(t_call 1 body)
  t_eq "metadata note " "$(keys "{\"x\":$b}" x)" "two top-level keys"
  t_eq "The band shows nothing since this morning." "$(get "$b" note)"
  t_eq "band_state chat_tokens claude_code_version methods pending_update plan_route plugin_version policy_synced_at saving_tokens sent_at surface " "$(keys "$b" metadata)"
  t_eq 0.8.3 "$(get "$b" metadata.plugin_version)"
  t_eq desktop "$(get "$b" metadata.surface)"
  t_eq claude_subscription "$(get "$b" metadata.plan_route)"
  t_eq observe_only "$(get "$b" metadata.band_state)"
  t_eq 211000 "$(get "$b" metadata.chat_tokens)"
  t_eq 2026-12-08T10:00:00Z "$(get "$b" metadata.policy_synced_at)"
  t_eq 2026-12-08T10:00:00Z "$(get "$b" metadata.sent_at)"
  t_eq on "$(get "$b" metadata.methods.handoff)"
  t_eq off "$(get "$b" metadata.methods.effort_default)"
  # never a severity, kind, label, hardware, path or content field
  local k
  for k in severity kind labels hardware content prompt path email; do
    t_lacks "$b" "\"$k\""
  done
  t_lacks "$b" "$T_ALIAS"
  t_lacks "$b" "$HOME"
}

test_unknown_numbers_are_null_never_zero() {
  policy "$FIX/policy-w34.json"
  answer 201 '{"reference":"7","acknowledgement":"no_email"}'
  send "hello" cli "Not A Token" - 0 >/dev/null
  local b; b=$(t_call 1 body)
  t_eq z "$(typ "$b" metadata.chat_tokens)" "a chat size of 0 is unknown"
  t_eq z "$(typ "$b" metadata.saving_tokens)" "no savings block: null"
  t_eq z "$(typ "$b" metadata.claude_code_version)" "self-check not run: null"
  t_eq z "$(typ "$b" metadata.pending_update)"
  t_eq z "$(typ "$b" metadata.plan_route)" "a bad token is null"
  t_eq z "$(typ "$b" metadata.band_state)"
  t_eq cli "$(get "$b" metadata.surface)"
  send "hello" laptop x y nope >/dev/null
  b=$(t_call 2 body)
  t_eq unknown "$(get "$b" metadata.surface)" "outside cli|desktop|ide: unknown"
  t_eq z "$(typ "$b" metadata.chat_tokens)"
}

test_known_versions_saving_and_pending_update() {
  policy "$FIX/policy-w34.json"
  local d; d=$(aionas_savings_dir)
  mkdir -p "$d/update"
  printf '2.1.330\n' >"$d/update/claude_version"
  printf '0.8.4\n' >"$d/update/latest"
  local p; p=$(mktemp "$T_ROOT/pol.XXXXXX")
  sed 's/"me":/"savings": {"money_kind": "api_value", "today_usd": 1.5, "since_on_usd": 40, "today_tokens": 1400000, "since_on_tokens": 1894400000, "since_on_date": "2026-10-21", "counted_days": 13, "as_of": "2026-12-08T09:00:00Z"}, "me":/' "$FIX/policy-w34.json" >"$p"
  policy "$p"
  answer 201 '{"reference":"55","acknowledgement":"queued"}'
  send "note" >/dev/null
  local b; b=$(t_call 1 body)
  t_eq 2.1.330 "$(get "$b" metadata.claude_code_version)"
  t_eq 0.8.4 "$(get "$b" metadata.pending_update)"
  t_eq 1894400000 "$(get "$b" metadata.saving_tokens)"
}

test_preview_is_what_is_sent() {
  policy "$FIX/policy-w34.json"
  local pv
  pv=$(AIONAS_SESSION_ID=sess-1 bash "$NOTE_SH" preview ide gateway active 5000)
  t_eq 0 $?
  t_eq 0 "$(t_calls)" "preview makes no call"
  answer 201 '{"reference":"9"}'
  send "x" ide gateway active 5000 >/dev/null
  local b; b=$(t_call 1 body)
  t_eq "$pv" "$(printf '%s' "$b" | sed 's/^{"note":"x","metadata"://; s/}$//')" "the panel's list is the sent metadata"
}

test_note_rules_empty_blank_and_over_1000_characters() {
  policy "$FIX/policy-w34.json"
  answer 201 '{"reference":"1"}'
  local out
  out=$(send "")
  t_eq 2 $?
  t_eq invalid "$out"
  out=$(send "
  ")
  t_eq 2 $?
  local long; long=$(awk 'BEGIN { for (i = 0; i < 1001; i++) printf "a" }')
  out=$(send "$long")
  t_eq 2 $?
  t_eq 0 "$(t_calls)" "nothing sent for a refused note"
  # 1000 Hebrew letters are 1000 characters (2000 bytes): accepted
  local he; he=$(awk 'BEGIN { for (i = 0; i < 1000; i++) printf "\327\251" }')
  out=$(send "$he")
  t_eq 0 $?
  t_eq 1 "$(t_calls)"
}

test_quotes_newlines_and_controls_are_escaped() {
  policy "$FIX/policy-w34.json"
  answer 201 '{"reference":"2"}'
  send 'line "one" \ back
line two	tab' >/dev/null
  local b; b=$(t_call 1 body)
  aionas_json_flatten <<<"$b" >/dev/null || t_fail "the body is valid JSON"
  t_contains "$b" '"note":"line \"one\" \\ back\nline two\ttab"'
}

test_errors_print_one_line_and_send_once() {
  policy "$FIX/policy-w34.json"
  local s out
  for s in 429 401 413 502 503 400; do
    answer "$s" '{"error":"x"}'
    out=$(send "help")
    t_eq 1 $?
    t_eq "error	$s" "$out"
  done
  export FAKE_CURL_EXIT=28
  out=$(send "help")
  t_eq 1 $?
  t_eq "error	000" "$out"
  t_eq 7 "$(t_calls)" "one try each, no retry"
}

test_reference_shape_and_no_url_taken() {
  policy "$FIX/policy-w34.json"
  answer 201 '{"reference":"https://github.com/x/y/issues/9","acknowledgement":"queued"}'
  t_eq "sent	-" "$(send "n")" "a URL is never shown as the reference"
  answer 201 '{"reference":42}'
  t_eq "sent	42" "$(send "n")"
}

test_the_note_is_never_left_on_disk() {
  policy "$FIX/policy-w34.json"
  answer 201 '{"reference":"3"}'
  send "SECRET-NOTE-SENTINEL" >/dev/null
  answer 503 '{"error":"unavailable"}'
  send "SECRET-NOTE-SENTINEL" >/dev/null
  local hits; hits=$(grep -rl 'SECRET-NOTE-SENTINEL' "$HOME" 2>/dev/null | wc -l | tr -d ' ')
  t_eq 0 "$hits" "no file under HOME holds the note"
}

test_usage_error() {
  t_rc 2 bash "$NOTE_SH" send cli
  t_rc 2 bash "$NOTE_SH" post cli a b 1
}

t_main "$@"
