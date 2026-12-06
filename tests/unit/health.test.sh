#!/usr/bin/env bash
# lib/health.sh + hooks/health-report.sh: the computer's health report (wave
# 34, foundation F; AIO-1142, AIO-1151, AIO-1146). Metadata only; sent only to
# a gateway that lists health_report; at most once a UTC day plus once after a
# change; null when unknown, never 0 / "ok".
. "$(dirname "$0")/../lib/harness.sh"
FIX="$T_REPO/tests/fixtures"
T0=1796724000 # 2026-12-08T10:00:00Z

w34() { # sync the wave-34 policy (plugin_rollout, health_report listed)
  t_enroll
  export AIONAS_NOW=${AIONAS_NOW:-$T0} FAKE_CURL_STATUS=200 FAKE_CURL_BODY="${1:-$FIX/policy-w34.json}"
  t_rc 0 aionas_policy_sync
  unset FAKE_CURL_BODY
  rm -rf "${FAKE_CURL_LOG:?}"/[0-9]* 2>/dev/null
}
sent_body() { t_call "$(t_calls)" body; }
body_get() { aionas_json_flatten <<<"$1" | aionas_json_get "$2"; }
body_type() { aionas_json_flatten <<<"$1" | aionas_json_type "$2"; }

test_not_sent_without_the_capability_or_enrollment() {
  t_enroll
  export AIONAS_NOW=$T0 FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/policy.json"
  aionas_policy_sync
  local n; n=$(t_calls)
  t_rc 1 aionas_health_report
  t_eq "$n" "$(t_calls)" "a call to an old gateway"
  w34
  t_unenroll
  t_rc 1 aionas_health_report
  t_eq 0 "$(t_calls)"
}

test_sends_the_g3_body_to_the_health_route() {
  w34
  t_rc 0 aionas_health_report
  t_eq 1 "$(t_calls)"
  t_eq POST "$(t_call 1 method)"
  t_eq https://gw.example.test/enroll/v1/health "$(t_call 1 url)"
  t_contains "$(t_call 1 headers)" "Authorization: Bearer $T_ALIAS"
  local b; b=$(sent_body)
  t_eq 1 "$(body_get "$b" schema)"
  t_eq 2026-12-08T10:00:00Z "$(body_get "$b" reported_at)"
  t_eq 0.7.0 "$(body_get "$b" plugin_version)" "read from plugin.json"
  t_eq z "$(body_type "$b" claude_code_version)" "unknown until the self-check ran"
  local c
  for c in collector tap scanner helpers; do
    t_eq unknown "$(body_get "$b" "components.$c.state")" "$c: unknown, never ok"
    t_eq z "$(body_type "$b" "components.$c.version")"
  done
  t_eq unknown "$(body_get "$b" settings.state)"
  t_eq a "$(body_type "$b" settings.drift_keys)"
  t_eq unknown "$(body_get "$b" usage_probe.code)"
  t_eq z "$(body_type "$b" usage_probe.at)"
  t_eq z "$(body_type "$b" last_sent.inventory)" "never sent is null, not 0"
  t_eq 2026-12-08T10:00:00Z "$(body_get "$b" last_sent.policy)" "from the cache's fetch time"
  t_eq unavailable "$(body_get "$b" update.button)"
  t_eq not_checked "$(body_get "$b" update.button_code)"
  t_eq z "$(body_type "$b" update.auto_update)" "no marketplace entry: unknown"
  t_eq o "$(body_type "$b" scripts)"
}

test_rollout_states_follow_the_switches_now() {
  w34
  # leftover_cleanup is false on the gateway: whatever its lane wrote, the
  # report says off_by_rollout (with the names of what it would do).
  aionas_health_set rollout.leftover_cleanup on - 0 - old-quota-poller
  aionas_health_set rollout.cursor_wrapper_removal failed - 0 write_denied cursor-hook-wrapper
  aionas_health_report
  local b; b=$(sent_body)
  t_eq on "$(body_get "$b" rollout.settings_fix.state)" "switched on, its lane not run yet"
  t_eq off_by_rollout "$(body_get "$b" rollout.leftover_cleanup.state)"
  t_eq old-quota-poller "$(body_get "$b" rollout.leftover_cleanup.items.0)"
  t_eq failed "$(body_get "$b" rollout.cursor_wrapper_removal.state)"
  t_eq write_denied "$(body_get "$b" rollout.cursor_wrapper_removal.code)"
  t_eq cursor-hook-wrapper "$(body_get "$b" rollout.cursor_wrapper_removal.items.0)"
  t_eq off_by_rollout "$(body_get "$b" rollout.auto_update_off.state)"
  t_eq z "$(body_type "$b" rollout.settings_fix.code)"
}

test_rollout_all_off_by_rollout_when_the_policy_is_stale() {
  w34
  AIONAS_NOW=$((T0 + 172801)) aionas_health_report
  local b s; b=$(sent_body)
  for s in settings_fix leftover_cleanup cursor_wrapper_removal auto_update_off; do
    t_eq off_by_rollout "$(body_get "$b" "rollout.$s.state")" "$s after 48 h"
  done
}

test_once_a_day_plus_once_after_a_change() {
  w34
  t_rc 0 aionas_health_report
  AIONAS_NOW=$((T0 + 60)) t_rc 1 aionas_health_report
  t_eq 1 "$(t_calls)" "unchanged, same day"
  aionas_health_set component.scanner failed 1.4.2 0 no_binary
  AIONAS_NOW=$((T0 + 120)) t_rc 1 aionas_health_report
  t_eq 1 "$(t_calls)" "a change within 10 minutes waits"
  AIONAS_NOW=$((T0 + 700)) t_rc 0 aionas_health_report
  t_eq 2 "$(t_calls)" "once after the change"
  t_eq failed "$(body_get "$(sent_body)" components.scanner.state)"
  t_eq no_binary "$(body_get "$(sent_body)" components.scanner.code)"
  AIONAS_NOW=$((T0 + 3000)) t_rc 1 aionas_health_report
  t_eq 2 "$(t_calls)"
  AIONAS_NOW=$((T0 + 86400)) t_rc 0 aionas_health_report
  t_eq 3 "$(t_calls)" "the next UTC day"
}

test_failed_send_is_tried_again_rejected_body_is_not() {
  w34
  FAKE_CURL_STATUS=503 t_rc 1 aionas_health_report
  AIONAS_NOW=$((T0 + 5)) t_rc 0 aionas_health_report
  t_eq 2 "$(t_calls)" "a 503 is tried at the next session start"
  t_fresh; w34
  FAKE_CURL_STATUS=400 t_rc 1 aionas_health_report
  AIONAS_NOW=$((T0 + 5)) t_rc 1 aionas_health_report
  t_eq 1 "$(t_calls)" "the same refused body again"
  t_eq 1 "$(cat "$(aionas_savings_dir)/counters/health_rejected_400")"
}

test_scripts_map_uses_manifest_names() {
  w34
  aionas_health_set component.aionas-plan-usage.sh ok v0.34.0-abc1234 "$T0"
  aionas_health_set component.aionas-scan-darwin-arm64 ok 1.1.1 "$T0"
  aionas_health_set component.otel-headers.sh failed - 0 sha_mismatch
  aionas_health_report
  local b; b=$(sent_body)
  t_eq v0.34.0-abc1234 "$(body_get "$b" scripts.aionas-plan-usage.sh)"
  t_eq 1.1.1 "$(body_get "$b" scripts.aionas-scan-darwin-arm64)"
  t_eq z "$(body_type "$b" scripts.otel-headers.sh)"
  t_eq failed "$(body_get "$b" components.otel-headers.sh.state)"
  t_eq 2026-12-08T10:00:00Z "$(body_get "$b" components.aionas-plan-usage.sh.last_ok_at)"
}

test_last_sent_from_senders_and_existing_stamps() {
  w34
  AIONAS_NOW=$((T0 - 100)) aionas_health_sent inventory
  t_rc 2 aionas_health_sent transcripts
  mkdir -p "$(aionas_savings_dir)/counters"; echo $((T0 - 200)) >"$(aionas_savings_dir)/counters/last_sent"
  aionas_health_report
  local b; b=$(sent_body)
  t_eq 2026-12-08T09:58:20Z "$(body_get "$b" last_sent.inventory)"
  t_eq 2026-12-08T09:56:40Z "$(body_get "$b" last_sent.counters)"
  t_eq z "$(body_type "$b" last_sent.retro)"
}

test_update_block_reads_selfcheck_autoupdate_and_ref_never_values() {
  w34
  mkdir -p "$(aionas_savings_dir)/update" "$HOME/.claude"
  printf 'ok\n' >"$(aionas_savings_dir)/update/selfcheck"
  printf '2.1.330\n' >"$(aionas_savings_dir)/update/claude_version"
  cat >"$HOME/.claude/settings.json" <<'EOF'
{"env": {"ANTHROPIC_BASE_URL": "https://secret-gw.example.test", "OTEL_EXPORTER_OTLP_HEADERS": "Authorization=Bearer sk-test-123"},
 "apiKeyHelper": "/Users/someone/.aionas/agent/api-key-helper.sh",
 "extraKnownMarketplaces": {"aionas": {"source": {"source": "github", "repo": "Aionas-AI/aionas-claude-plugins", "ref": "aionas-savings-v0.8.0"}, "autoUpdate": true}}}
EOF
  CLAUDE_CODE_VERSION=9.9.9 aionas_health_report
  local b; b=$(sent_body)
  t_eq ok "$(body_get "$b" update.button)"
  t_eq z "$(body_type "$b" update.button_code)"
  t_eq true "$(body_get "$b" update.auto_update)"
  t_eq aionas-savings-v0.8.0 "$(body_get "$b" update.marketplace_ref)"
  t_eq 2.1.330 "$(body_get "$b" claude_code_version)" "from the self-check, not the environment"
  t_lacks "$b" secret-gw; t_lacks "$b" sk-test; t_lacks "$b" /Users; t_lacks "$b" someone
  t_lacks "$b" "$HOME"
  # a ref that is not a plain name is not copied
  sed 's|"ref": "aionas-savings-v0.8.0"|"ref": "feature/x y"|' "$HOME/.claude/settings.json" >"$HOME/s2" && mv "$HOME/s2" "$HOME/.claude/settings.json"
  AIONAS_NOW=$((T0 + 86400)) aionas_health_report
  t_eq unlisted_ref "$(body_get "$(sent_body)" update.marketplace_ref)"
}

test_set_drops_paths_and_values() {
  t_rc 0 aionas_health_set settings drifted - 0 - "env.OTEL_EXPORTER_OTLP_ENDPOINT,/Users/me/x,a b,me@example.com,~/.claude,statusLine"
  t_eq "$(printf 'drifted\t-\t0\t-\tenv.OTEL_EXPORTER_OTLP_ENDPOINT,statusLine')" "$(cat "$(aionas_savings_dir)/health/settings")"
  t_rc 2 aionas_health_set ../evil ok
  t_rc 2 aionas_health_set settings "Not A Token"
  t_rc 0 aionas_health_set component.tap ok "/bad/version" notanumber "bad code"
  t_eq "$(printf 'ok\t-\t0\t-\t')" "$(cat "$(aionas_savings_dir)/health/component.tap")"
}

test_a_planted_line_cannot_put_a_path_in_the_body() {
  w34
  mkdir -p "$(aionas_savings_dir)/health"
  printf 'drifted\t-\t0\t-\t/Users/me/secret,ok_key\n' >"$(aionas_savings_dir)/health/settings"
  printf 'ok\t/Users/me\t0\t/x\t\n' >"$(aionas_savings_dir)/health/component.collector"
  printf 'ok\t-\t0\t-\t\n' >"$(aionas_savings_dir)/health/component.BAD NAME"
  aionas_health_report
  local b; b=$(sent_body)
  t_lacks "$b" /Users
  t_eq ok_key "$(body_get "$b" settings.drift_keys.0)"
  t_eq z "$(body_type "$b" components.collector.version)"
  t_lacks "$b" "BAD NAME"
}

test_client_side_check_refuses_a_bad_body() {
  local f; f=$(mktemp "$T_ROOT/b.XXXXXX")
  aionas_health_build >"$f"
  t_ok aionas_health_check "$f"
  printf '{"schema":1,"settings":{"state":"drifted","drift_keys":["/Users/me/.claude"]}}' >"$f"; t_not aionas_health_check "$f"
  printf '{"schema":1,"note":"x"}' >"$f"; t_not aionas_health_check "$f" "unknown top-level key"
  printf '{"schema":1,"settings":{"state":"me@example.com"}}' >"$f"; t_not aionas_health_check "$f"
  printf '{"schema":1,"settings":{"state":"a b"}}' >"$f"; t_not aionas_health_check "$f"
  { printf '{"schema":1,"settings":{"drift_keys":['; for i in $(seq 1 17); do printf '"k%s",' "$i"; done; printf '"k"]}}'; } >"$f"
  t_not aionas_health_check "$f" "more than 16 drift keys"
  { printf '{"schema":1,"components":{'; for i in $(seq 1 33); do printf '"c%s":{"state":"ok"},' "$i"; done; printf '"z":{"state":"ok"}}}'; } >"$f"
  t_not aionas_health_check "$f" "more than 32 components"
  { printf '{"schema":1,"plugin_version":"'; head -c 9000 /dev/zero | tr '\0' a; printf '"}'; } >"$f"
  t_not aionas_health_check "$f" "over 8 KB"
}

test_a_body_failing_the_check_is_dropped_and_counted() {
  w34
  aionas_health_build() { printf '{"schema":1,"settings":{"state":"/Users/me"}}\n'; }
  t_rc 1 aionas_health_report
  t_eq 0 "$(t_calls)"
  t_eq 1 "$(cat "$(aionas_savings_dir)/counters/health_dropped")"
}

test_hook_self_checks_and_reports_under_claude_code_only() {
  w34
  export CLAUDE_PLUGIN_ROOT="$T_PLUGIN"
  unset CLAUDE_PID
  printf '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}' | bash "$T_PLUGIN/hooks/health-report.sh"
  t_eq unavailable:no_pid "$(cat "$(aionas_savings_dir)/update/selfcheck")"
  t_eq 1 "$(t_calls)"
  t_eq https://gw.example.test/enroll/v1/health "$(t_call 1 url)"
  t_eq no_pid "$(body_get "$(t_call 1 body)" update.button_code)"
  t_fresh; w34
  printf '{"cursor_version":"1.7.0","hook_event_name":"sessionStart","conversation_id":"c1"}' | bash "$T_PLUGIN/hooks/health-report.sh"
  t_eq 0 "$(t_calls)" "under Cursor"
  t_ok test ! -e "$(aionas_savings_dir)/update/selfcheck"
  t_fresh; w34; t_unenroll
  printf '{"session_id":"s1","hook_event_name":"SessionStart"}' | bash "$T_PLUGIN/hooks/health-report.sh"
  t_eq 0 "$(t_calls)"
  t_ok test ! -e "$(aionas_savings_dir)/update/selfcheck"
}

t_main "$@"
