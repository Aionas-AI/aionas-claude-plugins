#!/usr/bin/env bash
# lib/insights.sh + lib/insights-cooldown.sh + hooks/insights-sync.sh: the
# person's recommendations from GET /enroll/v1/savings/insights (AIO-1147
# plugin half; W34-5, W34-12). Fetched only from a gateway that lists
# savings_insights, at most hourly, cached for the panel; cooldowns kept on
# the computer and sent as suppress=.
. "$(dirname "$0")/../lib/harness.sh"
FIX="$T_REPO/tests/fixtures"
T0=1796724000 # 2026-12-08T10:00:00Z
DAY=86400

libs() {
  # shellcheck disable=SC1091
  . "$T_PLUGIN/lib/insights-cooldown.sh"
  # shellcheck disable=SC1091
  . "$T_PLUGIN/lib/insights.sh"
}

# policy FIXTURE: sync that policy answer (a fresh curl log afterwards).
policy() {
  t_enroll
  export AIONAS_NOW=${AIONAS_NOW:-$T0} FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$1"
  t_rc 0 aionas_policy_sync
  unset FAKE_CURL_BODY
  FAKE_CURL_LOG=$(mktemp -d "$T_ROOT/curl.XXXXXX"); export FAKE_CURL_LOG
}

w33_policy() { # a wave-33 gateway: its three capabilities, nothing new
  local f; f=$(mktemp "$T_ROOT/p33.XXXXXX")
  printf '{"methods":[{"method_id":"handoff","state":"on","required":false,"self_override_allowed":true,"self_release_allowed":true}],"overrides":[],"capabilities":["counters_client","requests_client","limit_guard"]}' >"$f"
  echo "$f"
}

# A fixed clock offset for the tz parameter.
fake_date() {
  local f; f=$(mktemp "$T_ROOT/date.XXXXXX")
  printf '#!/usr/bin/env bash\necho "%s"\n' "$1" >"$f"
  chmod +x "$f"
  export AIONAS_DATE=$f
}

test_no_call_without_the_capability_or_enrollment() {
  libs
  policy "$FIX/policy.json" # no capabilities at all
  t_rc 5 aionas_insights_sync
  policy "$(w33_policy)"
  t_rc 5 aionas_insights_sync
  t_eq 0 "$(t_calls)" "an old gateway is never asked"
  t_unenroll
  t_rc 3 aionas_insights_sync
  t_eq 0 "$(t_calls)"
}

test_fetches_with_lang_tz_and_caches_a_valid_answer() {
  libs
  policy "$FIX/policy-w34.json"
  fake_date +0200
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/insights-3.json"
  t_rc 0 aionas_insights_sync
  t_eq 1 "$(t_calls)"
  t_eq GET "$(t_call 1 method)"
  t_eq "https://gw.example.test/enroll/v1/savings/insights?lang=en&tz=120" "$(t_call 1 url)"
  t_contains "$(t_call 1 headers)" "Authorization: Bearer $T_ALIAS"
  t_eq "" "$(cat "$FAKE_CURL_LOG/1/body" 2>/dev/null)" "a GET carries no body"
  cmp -s "$FIX/insights-3.json" "$(aionas_savings_dir)/insights.json" || t_fail "the answer is cached as it came"
  t_eq "$T0	en" "$(cat "$(aionas_savings_dir)/insights.meta")"
  t_contains "$(aionas_insights_cached)" '"id": "compact_earlier"'
  t_eq 1 "$(aionas_insights_cached | wc -l | tr -d ' ')" "one line for the panel"
}

test_tz_is_minutes_east_and_left_out_when_unusable() {
  libs
  fake_date -0500
  t_eq -300 "$(aionas_insights_tz)"
  fake_date +0530
  t_eq 330 "$(aionas_insights_tz)"
  fake_date +1400
  t_eq 840 "$(aionas_insights_tz)"
  fake_date +1500
  t_rc 1 aionas_insights_tz
  fake_date -1300
  t_rc 1 aionas_insights_tz
  fake_date garbage
  t_rc 1 aionas_insights_tz
  t_eq "lang=en" "$(aionas_insights_query)" "no tz: left out, never guessed"
}

test_at_most_hourly_even_after_a_failure() {
  libs
  policy "$FIX/policy-w34.json"
  export FAKE_CURL_STATUS=503 FAKE_CURL_BODY="$FIX/insights-3.json"
  t_rc 1 aionas_insights_sync
  t_eq 1 "$(t_calls)"
  export AIONAS_NOW=$((T0 + 3599)) FAKE_CURL_STATUS=200
  t_rc 6 aionas_insights_sync
  t_eq 1 "$(t_calls)" "not again within the hour"
  export AIONAS_NOW=$((T0 + 3600))
  t_rc 0 aionas_insights_sync
  t_eq 2 "$(t_calls)"
}

test_a_refused_or_broken_answer_keeps_the_last_good_cache() {
  libs
  policy "$FIX/policy-w34.json"
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/insights-3.json"
  t_rc 0 aionas_insights_sync
  local f; f=$(mktemp "$T_ROOT/bad.XXXXXX")
  local body
  for body in '{"error":"enrollment_alias_required"}' '{"schema":2,"recommendations":[]}' '{"schema":1,"recommendations":null}' '{"schema":1,' 'not json'; do
    printf '%s' "$body" >"$f"
    export AIONAS_NOW=$((AIONAS_NOW + 3600)) FAKE_CURL_BODY=$f FAKE_CURL_STATUS=200
    t_rc 1 aionas_insights_sync
    cmp -s "$FIX/insights-3.json" "$(aionas_savings_dir)/insights.json" || t_fail "kept after: $body"
  done
  export AIONAS_NOW=$((AIONAS_NOW + 3600)) FAKE_CURL_STATUS=401 FAKE_CURL_BODY="$FIX/insights-0.json"
  t_rc 1 aionas_insights_sync
  cmp -s "$FIX/insights-3.json" "$(aionas_savings_dir)/insights.json" || t_fail "a 401 writes no partial data"
  # too big for a cache (64 KB)
  awk 'BEGIN { printf "{\"schema\":1,\"recommendations\":[],\"pad\":\""; for (i = 0; i < 70000; i++) printf "x"; printf "\"}" }' >"$f"
  export AIONAS_NOW=$((AIONAS_NOW + 3600)) FAKE_CURL_STATUS=200 FAKE_CURL_BODY=$f
  t_rc 1 aionas_insights_sync
  cmp -s "$FIX/insights-3.json" "$(aionas_savings_dir)/insights.json" || t_fail "an oversized answer is refused"
  local left; left=$(find "$(aionas_savings_dir)" -name '.insights.resp.*' | wc -l | tr -d ' ')
  t_eq 0 "$left" "no response file left behind"
}

test_the_cache_is_not_drawn_once_the_capability_is_gone() {
  libs
  policy "$FIX/policy-w34.json"
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/insights-3.json"
  t_rc 0 aionas_insights_sync
  t_ok aionas_insights_cached >/dev/null
  policy "$(w33_policy)"
  t_rc 1 aionas_insights_cached
}

test_language_switch_fetches_again_at_once() {
  libs
  policy "$FIX/policy-w34.json"
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/insights-3.json"
  t_rc 0 aionas_insights_sync
  t_rc 6 aionas_insights_sync force "same language: the hour holds"
  t_ok aionas_insights_set_lang he
  t_rc 2 aionas_insights_set_lang fr
  export FAKE_CURL_BODY="$FIX/insights-3-he.json"
  t_rc 0 aionas_insights_sync force
  t_eq 2 "$(t_calls)"
  t_contains "$(t_call 2 url)" "?lang=he"
  t_eq he "$(cut -f2 "$(aionas_savings_dir)/insights.meta")"
}

test_cooldowns_shown_day_then_held_seven_days_at_most_three_times() {
  libs
  export AIONAS_NOW=$T0
  t_ok aionas_insight_shown compact_earlier
  t_eq "" "$(aionas_insight_suppressed)" "shown today: it stays on the panel"
  export AIONAS_NOW=$((T0 + DAY))
  t_eq compact_earlier "$(aionas_insight_suppressed)" "after its day: held back"
  t_ok aionas_insight_shown compact_earlier # drawn from an old cache: no new cycle
  t_eq compact_earlier "$(aionas_insight_suppressed)"
  export AIONAS_NOW=$((T0 + 7 * DAY))
  t_eq "" "$(aionas_insight_suppressed)" "back after 7 days"
  t_ok aionas_insight_shown compact_earlier # second time
  export AIONAS_NOW=$((T0 + 14 * DAY))
  t_ok aionas_insight_shown compact_earlier # third time
  t_eq "" "$(aionas_insight_suppressed)"
  export AIONAS_NOW=$((T0 + 15 * DAY))
  t_eq compact_earlier "$(aionas_insight_suppressed)"
  export AIONAS_NOW=$((T0 + 60 * DAY))
  t_ok aionas_insight_shown compact_earlier
  t_eq compact_earlier "$(aionas_insight_suppressed)" "never a fourth time"
}

test_dismissed_thirty_days_acted_fourteen() {
  libs
  export AIONAS_NOW=$T0
  t_ok aionas_insight_dismissed unused_tools
  t_ok aionas_insight_acted opus_subagents
  t_eq "unused_tools,opus_subagents" "$(aionas_insight_suppressed)"
  export AIONAS_NOW=$((T0 + 14 * DAY))
  t_eq unused_tools "$(aionas_insight_suppressed)" "acted: rechecked after 14 days"
  export AIONAS_NOW=$((T0 + 30 * DAY))
  t_eq "" "$(aionas_insight_suppressed)" "dismissed: back after 30 days"
}

test_suppress_goes_in_the_query_ids_only_and_capped() {
  libs
  policy "$FIX/policy-w34.json"
  t_ok aionas_insight_dismissed unused_tools
  t_ok aionas_insight_dismissed cold_resume
  t_rc 2 aionas_insight_dismissed 'Bad Id'
  t_rc 2 aionas_insight_dismissed 'a/b'
  t_rc 2 aionas_insight_dismissed ''
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/insights-3.json"
  t_rc 0 aionas_insights_sync
  t_contains "$(t_call 1 url)" "&suppress=unused_tools,cold_resume"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do aionas_insight_dismissed "kind$i"; done
  t_eq 13 "$(aionas_insight_suppressed | tr ',' '\n' | wc -l | tr -d ' ')" "at most 13 ids"
  # the file keeps ids and times only
  t_lacks "$(cat "$(aionas_savings_dir)/insights-cooldown.tsv")" "Compact around"
}

test_hook_runs_the_sync_and_stays_silent_under_cursor() {
  policy "$FIX/policy-w34.json"
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/insights-1.json"
  local out
  out=$(printf '{"session_id":"s1","cursor_version":"1.7.0","hook_event_name":"sessionStart"}' | bash "$T_PLUGIN/hooks/insights-sync.sh")
  t_eq 0 $?
  t_eq "" "$out"
  t_eq 0 "$(t_calls)" "Cursor: no call"
  out=$(printf '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}' | bash "$T_PLUGIN/hooks/insights-sync.sh")
  t_eq 0 $?
  t_eq "" "$out" "prints nothing"
  t_eq 1 "$(t_calls)"
  t_contains "$(t_call 1 url)" "/enroll/v1/savings/insights?lang=en"
}

test_hook_never_fails_unenrolled_or_old_gateway() {
  t_unenroll
  t_rc 0 bash "$T_PLUGIN/hooks/insights-sync.sh" </dev/null
  policy "$FIX/policy.json"
  t_rc 0 bash "$T_PLUGIN/hooks/insights-sync.sh" </dev/null
  t_eq 0 "$(t_calls)"
}

t_main "$@"
