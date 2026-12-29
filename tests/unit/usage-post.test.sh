#!/usr/bin/env bash
# commands/aionas-usage-post.sh: the mod's rate-limit windows to
# POST /cc-quota/v1/samples (wave 34, AIO-1134). Every test has its own HOME,
# a fake curl and a pinned clock; no real gateway or login is touched.
. "$(dirname "$0")/../lib/harness.sh"

CMD="$T_PLUGIN/commands/aionas-usage-post.sh"
UUID=66da5747-7dd0-408b-8696-cf496cfb72d1
ORGUUID=11111111-2222-3333-4444-555555555555
NOW0=1792490400 # 2026-10-20T10:00:00Z
RESET7=$((NOW0 + 3 * 86400))
RESET5=$((NOW0 + 3 * 3600))

# setup [CAPABILITY...]: enrolled, a Claude login file, a policy that lists the
# capabilities given (default plugin_rollout), a pinned clock.
setup() {
  t_enroll
  export AIONAS_NOW=$NOW0 TZ=UTC
  unset CLAUDECODE CURSOR_VERSION
  login subscription
  policy "${@:-plugin_rollout}"
}
login() {
  cat >"$HOME/.claude.json" <<JSON
{"userID":"SECRET-USER-ID","oauthAccount":{"accountUuid":"$UUID","emailAddress":"CANARY-EMAIL@example.com","billingType":"$1","organizationType":"claude_team","organizationUuid":"$ORGUUID","organizationName":"Example Org"}}
JSON
}
policy() {
  mkdir -p "$(aionas_savings_dir)"
  { printf 'V\t1\nF\t%s\n' "$NOW0"; for c in "$@"; do printf 'C\t%s\n' "$c"; done; } >"$(aionas_savings_dir)/policy.cache"
}
post() { bash "$CMD" "$@"; }
modlast() { echo "$(aionas_savings_dir)/usage/mod.last"; }
body() { t_call "$(t_calls)" body; }

test_the_five_hour_reading_is_kept_locally_even_without_the_capability() {
  setup some_other_capability
  t_eq skipped_no_capability "$(post five_hour 63 $RESET5)"
  t_eq 0 "$(t_calls)"
  t_eq "63|$RESET5|$NOW0" "$(cat "$(aionas_savings_dir)/usage/mod5h.last")"
  t_eq false "$([ -e "$(modlast)" ] && echo true || echo false)" "mod.last stays a record of posts"
  t_eq skipped_no_capability "$(post seven_day 40 $RESET7)"
  t_eq "63|$RESET5|$NOW0" "$(cat "$(aionas_savings_dir)/usage/mod5h.last")" "the weekly figure is not kept"
}

test_a_weekly_post_has_exactly_the_wire_body() {
  setup
  t_eq posted "$(post seven_day 41 $RESET7)"
  t_eq 1 "$(t_calls)"
  t_eq POST "$(t_call 1 method)"
  t_contains "$(t_call 1 url)" "/cc-quota/v1/samples"
  t_eq "{\"tool\":\"claude_code\",\"source\":\"mod\",\"observed_at\":\"2026-10-20T10:00:00Z\",\"account_uuid\":\"$UUID\",\"organization_uuid\":\"$ORGUUID\",\"organization_name\":\"Example Org\",\"collector_version\":\"$(aionas_plugin_version)\",\"windows\":[{\"kind\":\"weekly_all\",\"window_minutes\":10080,\"used_percent\":41,\"resets_at\":\"2026-10-23T10:00:00Z\"}]}" "$(body)"
  t_contains "$(t_call 1 headers)" "$T_ALIAS"
}

test_a_five_hour_post_uses_300_minutes() {
  setup
  t_eq posted "$(post five_hour 55 $RESET5)"
  t_contains "$(body)" '"kind":"five_hour","window_minutes":300,"used_percent":55,"resets_at":"2026-10-20T13:00:00Z"'
}

test_nothing_personal_leaves() {
  setup
  post seven_day 41 $RESET7 >/dev/null
  t_lacks "$(body)" "CANARY-EMAIL"
  t_lacks "$(body)" "SECRET-USER-ID"
  t_lacks "$(body)" "emailAddress"
  t_lacks "$(body)" "usage_raw"
  t_lacks "$(body)" '"plan"'
  t_lacks "$(body)" "$HOME"
}

test_an_old_gateway_gets_nothing() {
  setup counters_client requests_client limit_guard
  t_eq skipped_no_capability "$(post seven_day 41 $RESET7)"
  t_eq 0 "$(t_calls)"
  t_not test -e "$(modlast)"
  rm -f "$(aionas_savings_dir)/policy.cache"
  t_eq skipped_no_capability "$(post seven_day 41 $RESET7)"
  t_eq 0 "$(t_calls)"
}

test_a_computer_that_is_not_enrolled_sends_nothing() {
  setup
  t_unenroll
  t_eq skipped_not_enrolled "$(post seven_day 41 $RESET7)"
  t_eq 0 "$(t_calls)"
}

test_without_both_ids_nothing_is_sent_and_it_is_counted() {
  setup
  printf '{"oauthAccount":{"accountUuid":"%s","billingType":"subscription"}}' "$UUID" >"$HOME/.claude.json"
  t_eq skipped_no_ids "$(post seven_day 41 $RESET7)"
  t_eq 0 "$(t_calls)"
  t_eq 1 "$(cat "$(aionas_savings_dir)/counters/usage_post_no_ids")"
  rm -f "$HOME/.claude.json"
  t_eq skipped_no_ids "$(post seven_day 41 $RESET7)"
  t_eq 2 "$(cat "$(aionas_savings_dir)/counters/usage_post_no_ids")"
}

test_the_ids_never_come_from_desktop_environment_variables() {
  setup
  rm -f "$HOME/.claude.json"
  export CLAUDE_CODE_ACCOUNT_UUID=$UUID CLAUDE_CODE_ORGANIZATION_UUID=$ORGUUID ANTHROPIC_ACCOUNT_UUID=$UUID
  t_eq skipped_no_ids "$(post seven_day 41 $RESET7)"
  t_eq 0 "$(t_calls)"
}

test_an_api_key_login_sends_nothing() {
  setup
  login api
  t_eq skipped_no_ids "$(post seven_day 41 $RESET7)"
  t_eq 0 "$(t_calls)"
}

test_the_same_percent_is_not_sent_again_but_is_confirmed() {
  setup
  post seven_day 41 $RESET7 >/dev/null
  export AIONAS_NOW=$((NOW0 + 1200))
  t_eq unchanged "$(post seven_day 41 $RESET7)"
  t_eq 1 "$(t_calls)"
  t_eq "$NOW0	weekly_all	41	$RESET7	$((NOW0 + 1200))" "$(cat "$(modlast)")" "epoch stays, seen moves"
}

test_weekly_changes_are_sent_at_most_every_10_minutes() {
  setup
  post seven_day 41 $RESET7 >/dev/null
  export AIONAS_NOW=$((NOW0 + 599))
  t_eq throttled "$(post seven_day 42 $RESET7)"
  t_eq 1 "$(t_calls)"
  export AIONAS_NOW=$((NOW0 + 600))
  t_eq posted "$(post seven_day 42 $RESET7)"
  t_eq 2 "$(t_calls)"
  t_contains "$(body)" '"used_percent":42'
}

test_a_new_weekly_reset_is_a_change_but_a_one_second_jitter_is_not() {
  setup
  post seven_day 41 $RESET7 >/dev/null
  export AIONAS_NOW=$((NOW0 + 700))
  t_eq unchanged "$(post seven_day 41 $((RESET7 + 1)))"
  t_eq posted "$(post seven_day 41 $((RESET7 + 7 * 86400)))"
}

test_five_hour_only_on_a_crossing_or_a_new_reset() {
  setup
  t_eq posted "$(post five_hour 10 $RESET5)"
  export AIONAS_NOW=$((NOW0 + 60))
  t_eq unchanged "$(post five_hour 49 $RESET5)"
  t_eq posted "$(post five_hour 50 $RESET5)"
  t_eq unchanged "$(post five_hour 79 $RESET5)"
  t_eq posted "$(post five_hour 80 $RESET5)"
  t_eq unchanged "$(post five_hour 89 $RESET5)"
  t_eq posted "$(post five_hour 90 $RESET5)"
  t_eq unchanged "$(post five_hour 99 $RESET5)"
  t_eq posted "$(post five_hour 100 $RESET5)"
  t_eq posted "$(post five_hour 3 $((RESET5 + 18000)))" "a new window"
  t_eq 6 "$(t_calls)"
}

test_five_hour_goes_again_once_its_last_post_is_10_minutes_old() {
  setup
  t_eq posted "$(post five_hour 12 $RESET5)"
  export AIONAS_NOW=$((NOW0 + 599))
  t_eq unchanged "$(post five_hour 12 $RESET5)"
  t_eq 1 "$(t_calls)"
  export AIONAS_NOW=$((NOW0 + 600))
  t_eq posted "$(post five_hour 12 $RESET5)"
  t_eq 2 "$(t_calls)"
  t_contains "$(body)" '"kind":"five_hour","window_minutes":300,"used_percent":12'
}

test_the_two_windows_keep_separate_lines() {
  setup
  post seven_day 41 $RESET7 >/dev/null
  post five_hour 12 $RESET5 >/dev/null
  t_eq 2 "$(wc -l <"$(modlast)" | tr -d ' ')"
  t_contains "$(cat "$(modlast)")" "weekly_all	41"
  t_contains "$(cat "$(modlast)")" "five_hour	12"
  export AIONAS_NOW=$((NOW0 + 900))
  post seven_day 43 $RESET7 >/dev/null
  t_contains "$(cat "$(modlast)")" "five_hour	12" "the other window is kept"
}

test_a_repeat_the_gateway_stored_as_zero_rows_is_a_success() {
  setup
  printf '{"stored":0}' >"$T_ROOT/zero.json"
  FAKE_CURL_BODY="$T_ROOT/zero.json" t_eq posted "$(FAKE_CURL_BODY="$T_ROOT/zero.json" post seven_day 41 $RESET7)"
  t_ok test -s "$(modlast)"
}

test_a_failed_send_records_nothing_and_exits_1() {
  setup
  FAKE_CURL_STATUS=500 bash "$CMD" seven_day 41 "$RESET7" >/dev/null
  t_eq 1 $?
  t_not test -e "$(modlast)"
  FAKE_CURL_EXIT=28 bash "$CMD" seven_day 41 "$RESET7" >/dev/null
  t_eq 1 $?
  t_not test -e "$(modlast)"
}

test_bad_arguments_are_refused() {
  setup
  t_rc 2 bash "$CMD"
  t_rc 2 bash "$CMD" three_day 41 "$RESET7"
  t_rc 2 bash "$CMD" seven_day 101 "$RESET7"
  t_rc 2 bash "$CMD" seven_day -1 "$RESET7"
  t_rc 2 bash "$CMD" seven_day 4.5 "$RESET7"
  t_rc 2 bash "$CMD" seven_day 41 0
  t_rc 2 bash "$CMD" seven_day 41 soon
  t_eq 0 "$(t_calls)"
}

test_the_mod_file_holds_numbers_and_kind_names_only() {
  setup
  post seven_day 41 $RESET7 >/dev/null
  t_ok grep -Eq '^[0-9]+	weekly_all	[0-9]+	[0-9]+	[0-9]+$' "$(modlast)"
}

test_no_lock_is_left_behind() {
  setup
  post seven_day 41 $RESET7 >/dev/null
  t_not test -d "$(aionas_savings_dir)/locks/usage-post.lock"
  t_eq "" "$(find "$(aionas_savings_dir)/usage" -name '.post*')"
}

test_the_mod_script_is_silent_under_a_failed_login_file() {
  setup
  printf 'not json' >"$HOME/.claude.json"
  t_eq skipped_no_ids "$(post seven_day 41 $RESET7)"
  t_eq 0 "$(t_calls)"
}

t_main "$@"
