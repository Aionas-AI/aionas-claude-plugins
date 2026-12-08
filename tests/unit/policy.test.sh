#!/usr/bin/env bash
# lib/policy.sh: sync, cache, session pins, lookups, overrides (AIO-855, W24-1/2, W24-P2)
. "$(dirname "$0")/../lib/harness.sh"
FIX="$T_REPO/tests/fixtures"
T0=1792490400 # 2026-10-20T10:00:00Z

sync_ok() { t_enroll; export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/policy.json"; t_rc 0 aionas_policy_sync; }

test_sync_calls_policy_route_with_alias_and_limits() {
  sync_ok
  t_eq 1 "$(t_calls)"
  t_eq GET "$(t_call 1 method)"
  t_eq https://gw.example.test/enroll/v1/savings/policy "$(t_call 1 url)"
  t_contains "$(t_call 1 headers)" "Authorization: Bearer $T_ALIAS"
  local args; args=$(t_call 1 args | tr '\n' ' ')
  t_contains "$args" "--connect-timeout 3 "
  t_contains "$args" "--max-time 5 "
  t_contains "$args" "--retry 0 "
  t_lacks "$args" "$T_ALIAS" "alias on the command line"
  t_eq "" "$(ls -A "$(aionas_savings_dir)" | grep '^\.auth' || true)" "header file left behind"
}

test_sync_writes_cache_rows() {
  sync_ok
  local c; c=$(cat "$(aionas_savings_dir)/policy.cache")
  t_contains "$c" "$(printf 'M\thandoff\ton\t0\t1\t1\t0')"
  t_contains "$c" "$(printf 'M\ttool_search\toff\t0\t0\t0\t0')"
  t_lacks "$c" output_trim "a method the plugin no longer has (AIO-1073)"
  t_contains "$c" "$(printf 'P\thandoff\tthreshold_tokens\tn\t200000')"
  t_contains "$c" "$(printf 'P\thandoff\tnested.x\ts\ty')"
  t_contains "$c" "$(printf 'O\tsubagent_sonnet\tself\t%s\t%s\tovr_1' $T0 $((T0 + 3600)))"
  t_contains "$c" "$(printf 'O\tseat_fit\trequested\t0\t0\tovr_2')"
  t_lacks "$c" not_a_method
  t_lacks "$c" "$(printf 'M\twrite_minimum')" "malformed state row kept"
  t_lacks "$c" "flaky" "reason text in the cache"
  t_ok test -f "$(aionas_savings_dir)/policy.json"
}

test_defaults_when_nothing_cached() {
  local m
  for m in $AIONAS_METHODS; do
    t_eq on "$(aionas_policy_state "$m")" "$m default"
    t_ok aionas_policy_active "$m"
  done
  t_ok aionas_policy_self_override_allowed handoff
  t_ok aionas_policy_self_release_allowed handoff
  t_not aionas_policy_self_override_allowed cache_guard
  t_not aionas_policy_self_release_allowed cache_guard
  t_rc 2 aionas_policy_state output_trim
}

test_lookups_follow_cache() {
  sync_ok
  t_eq on "$(aionas_policy_state handoff)"
  t_eq off "$(aionas_policy_state tool_search)"
  t_eq off "$(aionas_policy_state unused_services)" "released means off"
  t_eq on "$(aionas_policy_state cache_guard)" "required stays on"
  t_eq on "$(aionas_policy_state dispatcher)" "absent method is on"
  t_not aionas_policy_self_override_allowed tool_search
  t_not aionas_policy_self_override_allowed effort_default
  t_ok aionas_policy_self_release_allowed effort_default
  t_eq 55 "$(aionas_policy_param handoff idle_minutes)"
  t_rc 1 aionas_policy_param handoff missing
}

test_failed_sync_keeps_last_good_cache() {
  sync_ok
  local before; before=$(cat "$(aionas_savings_dir)/policy.cache")
  FAKE_CURL_EXIT=28 t_rc 1 aionas_policy_sync
  t_eq "$before" "$(cat "$(aionas_savings_dir)/policy.cache")" "timeout"
  FAKE_CURL_STATUS=503 t_rc 1 aionas_policy_sync
  FAKE_CURL_STATUS=401 t_rc 1 aionas_policy_sync
  local junk; junk=$(mktemp "$T_ROOT/junk.XXXXXX"); printf '<html>' >"$junk"
  FAKE_CURL_BODY=$junk t_rc 1 aionas_policy_sync
  printf '{"overrides":[]}' >"$junk"
  FAKE_CURL_BODY=$junk t_rc 1 aionas_policy_sync
  t_eq "$before" "$(cat "$(aionas_savings_dir)/policy.cache")" "after bad answers"
  t_eq off "$(aionas_policy_state tool_search)"
  t_eq 000 "$( (FAKE_CURL_EXIT=28 aionas_policy_sync); cut -d' ' -f2 "$(aionas_savings_dir)/sync.status")"
}

test_failed_sync_without_cache_means_the_defaults() {
  t_enroll
  FAKE_CURL_EXIT=7 t_rc 1 aionas_policy_sync
  t_ok test ! -e "$(aionas_savings_dir)/policy.cache"
  t_eq on "$(aionas_policy_state handoff)"
  t_eq on "$(aionas_policy_state tool_search)" "every method is on by default"
}

test_not_enrolled_makes_no_call() {
  t_rc 3 aionas_policy_sync
  t_eq 0 "$(t_calls)"
}

test_sync_lock_skips_second_sync() {
  t_enroll
  aionas_lock_try policy-sync 30
  t_rc 4 aionas_policy_sync
  t_eq 0 "$(t_calls)"
}

test_session_pin_holds_until_next_session() {
  sync_ok
  t_ok aionas_policy_pin sess-A
  local on; on=$(mktemp "$T_ROOT/p.XXXXXX")
  sed 's/"state": "off", "required": false, "self_override_allowed": false/"state": "on", "required": false, "self_override_allowed": true/' "$FIX/policy.json" >"$on"
  FAKE_CURL_BODY=$on t_rc 0 aionas_policy_sync
  t_eq off "$(aionas_policy_state tool_search sess-A)" "running session changed"
  t_ok aionas_policy_pin sess-A
  t_eq off "$(aionas_policy_state tool_search sess-A)" "re-pin replaced the pin"
  t_ok aionas_policy_pin sess-B
  t_eq on "$(aionas_policy_state tool_search sess-B)" "new session missed the change"
  t_eq on "$(aionas_policy_state tool_search)"
  t_rc 2 aionas_policy_pin '../x'
}

test_pin_without_cache_stays_on_defaults() {
  t_ok aionas_policy_pin s1
  sync_ok
  t_eq on "$(aionas_policy_state unused_services s1)"
  t_eq off "$(aionas_policy_state unused_services)"
  t_eq on "$(aionas_policy_state tool_search s1)" "the defaults"
}

test_pins_are_capped() {
  local i d; d="$(aionas_savings_dir)/sessions"
  for i in $(seq 1 205); do aionas_policy_pin "s$i"; done
  t_eq 200 "$(ls "$d" | wc -l | tr -d ' ')"
}

test_server_overrides_bypass_in_window() {
  sync_ok
  AIONAS_NOW=$((T0 + 60)) t_ok aionas_policy_bypassed subagent_sonnet
  AIONAS_NOW=$((T0 + 60)) t_not aionas_policy_active subagent_sonnet
  AIONAS_NOW=$((T0 + 3600)) t_not aionas_policy_bypassed subagent_sonnet
  AIONAS_NOW=$((T0 - 1)) t_not aionas_policy_bypassed subagent_sonnet
  AIONAS_NOW=$((T0 + 60)) t_ok aionas_policy_bypassed cache_alert
  AIONAS_NOW=$((T0 + 60)) t_not aionas_policy_bypassed seat_fit "a request is not a bypass"
}

test_local_override_applies_at_once_and_expires() {
  sync_ok
  aionas_policy_pin s1
  export AIONAS_NOW=$T0
  t_ok aionas_policy_active handoff s1
  t_ok aionas_override_local_add handoff 3600
  t_not aionas_policy_active handoff s1
  AIONAS_NOW=$((T0 + 3600)) t_ok aionas_policy_active handoff s1
  t_rc 2 aionas_override_local_add cache_guard 60
  t_rc 2 aionas_override_local_add handoff 0
  t_rc 2 aionas_override_local_add handoff 99999999
  t_rc 2 aionas_override_local_add handoff 60 requested
  AIONAS_NOW=$((T0 + 7200)) aionas_override_local_add tool_search 60
  t_eq 1 "$(wc -l <"$(aionas_savings_dir)/local-overrides.tsv" | tr -d ' ')" "expired row kept"
}

test_required_method_never_bypassed() {
  sync_ok
  printf 'cache_guard\tself\t0\t9999999999\n' >"$(aionas_savings_dir)/local-overrides.tsv"
  t_ok aionas_policy_active cache_guard
}

# --- rollout switches (AIO-1151, W34-3, W34-14) -----------------------------
# policy-w34.json: plugin_rollout listed; settings_fix and
# cursor_wrapper_removal true, leftover_cleanup and auto_update_off false.
sync_w34() { t_enroll; export AIONAS_NOW=$T0 FAKE_CURL_STATUS=200 FAKE_CURL_BODY="${1:-$FIX/policy-w34.json}"; t_rc 0 aionas_policy_sync; }
w34_with() { # JQ-less rewrite of the fixture: sed EXPR -> a new file
  local f; f=$(mktemp "$T_ROOT/pol.XXXXXX"); sed "$1" "$FIX/policy-w34.json" >"$f"; echo "$f"
}
switches_on() { local s o=""; for s in $AIONAS_ROLLOUT_SWITCHES; do aionas_policy_rollout_on "$s" && o="$o $s"; done; echo "${o# }"; }

test_rollout_rows_in_the_cache() {
  sync_w34
  local c; c=$(cat "$(aionas_savings_dir)/policy.cache")
  t_contains "$c" "$(printf 'R\tsettings_fix\t1')"
  t_contains "$c" "$(printf 'R\tleftover_cleanup\t0')"
  t_contains "$c" "$(printf 'R\tcursor_wrapper_removal\t1')"
  t_contains "$c" "$(printf 'R\tauto_update_off\t0')"
  t_contains "$c" "$(printf 'C\tplugin_rollout')"
  t_lacks "$c" "Test Person" "the me block is not cached"
}

test_rollout_on_only_when_listed_true_and_fresh() {
  sync_w34
  t_eq "settings_fix cursor_wrapper_removal" "$(switches_on)"
  t_rc 2 aionas_policy_rollout_on handoff
  t_rc 2 aionas_policy_rollout_on ""
  t_rc 2 aionas_policy_rollout_on "settings_fix x"
}

test_rollout_off_when_nothing_was_ever_fetched() {
  t_enroll
  t_eq "" "$(switches_on)"
}

test_rollout_off_on_an_old_gateway() {
  # 0.33 policy: no plugin_rollout, no rollout (tests/fixtures/policy.json has neither)
  sync_ok
  t_eq "" "$(switches_on)"
  # a gateway that sends rollout but does not list the capability: still off
  sync_w34 "$(w34_with 's/"plugin_rollout", //')"
  t_eq "" "$(switches_on)"
}

test_rollout_off_when_the_field_or_key_is_missing_or_not_boolean() {
  sync_w34 "$(w34_with 's/"rollout": {[^}]*},//')"
  t_eq "" "$(switches_on)" "rollout missing"
  sync_w34 "$(w34_with 's/"settings_fix": true, //')"
  t_eq "cursor_wrapper_removal" "$(switches_on)" "key missing"
  sync_w34 "$(w34_with 's/"settings_fix": true/"settings_fix": "true"/; s/"cursor_wrapper_removal": true/"cursor_wrapper_removal": 1/')"
  t_eq "" "$(switches_on)" "a string or a number is not true"
  sync_w34 "$(w34_with 's/"settings_fix": true/"settings_fix": null/')"
  t_not aionas_policy_rollout_on settings_fix
}

test_rollout_off_after_a_switch_is_turned_off_at_the_next_fetch() {
  sync_w34
  t_ok aionas_policy_rollout_on settings_fix
  aionas_policy_pin s1
  sync_w34 "$(w34_with 's/"settings_fix": true/"settings_fix": false/')"
  t_not aionas_policy_rollout_on settings_fix "a session pin must not keep it on"
}

test_rollout_failed_fetch_keeps_last_good_then_stale_is_off() {
  sync_w34
  FAKE_CURL_EXIT=28 t_rc 1 aionas_policy_sync
  FAKE_CURL_STATUS=503 t_rc 1 aionas_policy_sync
  t_ok aionas_policy_rollout_on settings_fix "the last good answer counts"
  AIONAS_NOW=$((T0 + 172800)) t_ok aionas_policy_rollout_on settings_fix "48 h is still fresh"
  AIONAS_NOW=$((T0 + 172801)) t_not aionas_policy_rollout_on settings_fix "older than 48 h: off"
  t_eq "" "$(AIONAS_NOW=$((T0 + 172801)); switches_on)"
}

test_rollout_off_with_a_fetch_time_in_the_future_or_malformed() {
  sync_w34
  local f; f="$(aionas_savings_dir)/policy.cache"
  AIONAS_NOW=$((T0 - 301)) t_not aionas_policy_rollout_on settings_fix "fetched in the future"
  AIONAS_NOW=$((T0 - 200)) t_ok aionas_policy_rollout_on settings_fix "a small clock skew"
  sed 's/^F\t.*/F\tx/' "$f" >"$f.n" && mv "$f.n" "$f"
  t_not aionas_policy_rollout_on settings_fix
  t_rc 1 aionas_policy_age
}

test_rollout_off_when_not_enrolled() {
  sync_w34
  t_unenroll
  t_eq "" "$(switches_on)"
}

test_policy_age() {
  sync_w34
  t_eq 0 "$(aionas_policy_age)"
  t_eq 90 "$(AIONAS_NOW=$((T0 + 90)); aionas_policy_age)"
}

# --- AIO-1169: savings prompts in the policy cache (ids and versions only) ---

sync_prompts() { t_enroll; export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/policy-prompts.json"; t_rc 0 aionas_policy_sync; }

test_prompt_entries_are_cached_one_per_section_without_text() {
  sync_prompts
  local c; c=$(cat "$(aionas_savings_dir)/policy.cache")
  t_contains "$c" "$(printf 'Q\tstart_context\tstart_context.analyze\ts\t3')"
  t_contains "$c" "$(printf 'Q\tmethods\tmethods.optimize\tn\t2')"
  t_lacks "$c" methods.second "a second entry for a section"
  t_lacks "$c" "../etc" "a prompt id with a path in it"
  t_lacks "$c" bad.version "a malformed version"
  t_lacks "$c" no.section "an entry without a section"
  t_eq 2 "$(grep -c '^Q' "$(aionas_savings_dir)/policy.cache")"
  t_eq "$(printf 'start_context\tstart_context.analyze\ts\t3\nmethods\tmethods.optimize\tn\t2')" "$(aionas_policy_prompts)"
  t_eq "$(printf 'n\t2')" "$(aionas_policy_prompt methods.optimize)"
  t_rc 1 aionas_policy_prompt methods.second
}

test_prompts_need_the_savings_prompts_capability() {
  t_enroll
  sed 's/, "savings_prompts"//' "$FIX/policy-prompts.json" >"$HOME/p.json"
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$HOME/p.json"
  t_rc 0 aionas_policy_sync
  t_eq "" "$(aionas_policy_prompts)"
  t_rc 1 aionas_policy_prompts
  t_rc 1 aionas_policy_prompt start_context.analyze
}

test_prompts_need_a_gateway_and_an_alias() {
  sync_prompts
  rm -f "$HOME/.aionas/agent/enrollment.json"
  t_rc 1 aionas_policy_prompts
  t_enroll
  t_rc 0 aionas_policy_prompts >/dev/null
  t_unenroll
  t_rc 1 aionas_policy_prompts
}

test_an_old_gateway_answer_has_no_prompt_rows() {
  sync_ok
  t_eq 0 "$(grep -c '^Q' "$(aionas_savings_dir)/policy.cache")"
  t_rc 1 aionas_policy_prompts
}

t_main "$@"
