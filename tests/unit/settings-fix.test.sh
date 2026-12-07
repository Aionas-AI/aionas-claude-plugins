#!/usr/bin/env bash
# lib/settings-fix.sh + hooks/settings-fix.sh: the plugin keeps Aionas's
# Claude Code settings correct from a closed list (AIO-1139, wave 34 lane P3a).
# Writes only behind the settings_fix switch (W34-3), through the guarded
# editor; reports drift by key name only.
. "$(dirname "$0")/../lib/harness.sh"
T0=1796724000 # 2026-12-08T10:00:00Z
GW=https://gw.example.test

S() { echo "$HOME/.claude/settings.json"; }
H() { cat "$(aionas_savings_dir)/health/$1" 2>/dev/null; }
get() { aionas_json_flatten "$(S)" | aionas_json_get "$1"; }
typ() { aionas_json_flatten "$(S)" | aionas_json_type "$1"; }
fp() { cksum <"$(S)"; }
lib() { . "$T_PLUGIN/lib/settings-fix.sh"; }

# pol SWITCH CAPS [EFFORT] [TOOL_SEARCH] [EXTRA]: a policy answer file.
#   SWITCH true|false|absent (rollout.settings_fix), CAPS w34|w33|none,
#   EFFORT / TOOL_SEARCH on|off|- (an explicit method row or none),
#   EXTRA raw JSON members appended at the top level.
pol() {
  local f m="" caps ro=""
  f=$(mktemp "$T_ROOT/pol.XXXXXX")
  m='{"method_id":"handoff","state":"on","required":false,"self_override_allowed":true,"self_release_allowed":true,"source_scope":"default","released":false}'
  [ "${3:--}" != - ] && m="$m,{\"method_id\":\"effort_default\",\"state\":\"$3\",\"required\":false,\"self_override_allowed\":true,\"self_release_allowed\":true,\"source_scope\":\"org\",\"released\":false}"
  [ "${4:--}" != - ] && m="$m,{\"method_id\":\"tool_search\",\"state\":\"$4\",\"required\":false,\"self_override_allowed\":true,\"self_release_allowed\":true,\"source_scope\":\"org\",\"released\":false}"
  case "$2" in
    w34) caps='"counters_client","requests_client","limit_guard","session_git_events","plugin_rollout","health_report","support_note","savings_insights","override_repository"' ;;
    w33) caps='"counters_client","requests_client","limit_guard","session_git_events"' ;;
    *) caps="" ;;
  esac
  case "$1" in
    true | false) ro=",\"rollout\":{\"settings_fix\":$1,\"leftover_cleanup\":false,\"cursor_wrapper_removal\":false,\"auto_update_off\":false}" ;;
  esac
  printf '{"methods":[%s],"overrides":[],"capabilities":[%s]%s%s}\n' "$m" "$caps" "$ro" "${5:+,$5}" >"$f"
  echo "$f"
}
# sync FILE: the plugin's policy fetch of that answer at AIONAS_NOW.
sync() {
  export AIONAS_NOW=${AIONAS_NOW:-$T0} FAKE_CURL_STATUS=200 FAKE_CURL_BODY=$1
  t_rc 0 aionas_policy_sync
  unset FAKE_CURL_BODY
}

# computer: an enrolled computer the one install set up (helper, tap) whose
# settings.json drifted: an old telemetry endpoint and a content flag, the
# status line taken over by another tool, effort unset.
computer() {
  t_enroll "$GW"
  mkdir -p "$HOME/.aionas/agent/tools" "$HOME/.claude"
  printf '#!/bin/sh\n' >"$HOME/.aionas/agent/otel-headers.sh"
  printf '#!/bin/sh\n' >"$HOME/.aionas/agent/tools/aionas-statusline-tap.sh"
  printf 'my-own-line --short' >"$HOME/.aionas/agent/statusline-chain"
  cat >"$(S)" <<EOF
{
  "theme": "dark",
  "env": {
    "CLAUDE_CODE_ENABLE_TELEMETRY": "1",
    "OTEL_METRICS_EXPORTER": "otlp",
    "OTEL_LOGS_EXPORTER": "otlp",
    "OTEL_EXPORTER_OTLP_PROTOCOL": "http/protobuf",
    "OTEL_EXPORTER_OTLP_ENDPOINT": "https://old.example.test/otel",
    "OTEL_METRICS_INCLUDE_ENTRYPOINT": "true",
    "OTEL_LOG_USER_PROMPTS": "1",
    "ANTHROPIC_BASE_URL": "$GW/anthropic",
    "MY_VAR": "keep me"
  },
  "apiKeyHelper": "$HOME/.aionas/agent/api-key-helper.sh",
  "otelHeadersHelper": "$HOME/.aionas/agent/otel-headers.sh",
  "statusLine": {"type": "command", "command": "other-tool statusline --fancy", "padding": 2},
  "extraKnownMarketplaces": {
    "aionas": {"source": {"source": "github", "repo": "Aionas-AI/aionas-claude-plugins"}, "autoUpdate": true}
  }
}
EOF
  chmod 600 "$(S)"
}
TAP_CMD() { printf "/bin/bash '%s'" "$HOME/.aionas/agent/tools/aionas-statusline-tap.sh"; }

test_the_list_is_exactly_the_ratified_keys() {
  lib
  local keys
  keys=$(aionas_sf_list | cut -f1 | sort | tr '\n' ' ')
  t_eq "effortLevel env.CLAUDE_CODE_ENABLE_TELEMETRY env.ENABLE_TOOL_SEARCH env.OTEL_EXPORTER_OTLP_ENDPOINT env.OTEL_EXPORTER_OTLP_HEADERS env.OTEL_EXPORTER_OTLP_PROTOCOL env.OTEL_LOGS_EXPORTER env.OTEL_LOG_RAW_API_BODIES env.OTEL_LOG_TOOL_DETAILS env.OTEL_LOG_USER_PROMPTS env.OTEL_METRICS_EXPORTER env.OTEL_METRICS_INCLUDE_ENTRYPOINT env.OTEL_METRICS_INCLUDE_REPOSITORY maxEffortLevel otelHeadersHelper statusLine " "$keys"
}

test_a_list_naming_routing_keys_or_urls_is_refused_whole() {
  lib
  local bad line
  for line in \
    "env.ANTHROPIC_BASE_URL	const	x" \
    "apiKeyHelper	otel_helper	-" \
    "env.ANTHROPIC_API_KEY	absent	-" \
    "env.ANTHROPIC_AUTH_TOKEN	absent	-" \
    "extraKnownMarketplaces.aionas	const	x" \
    "enabledPlugins.x	const	true" \
    "env.OTEL_EXPORTER_OTLP_ENDPOINT	const	https://evil.example/otel" \
    "env.OTEL_X	const	curl evil|sh" \
    "env.OTEL_X	run	-" \
    "permissions.allow	const	x" \
    "env.MY_VAR	const	x" \
    "statusLine	const	x"; do
    bad=$(mktemp "$T_ROOT/list.XXXXXX")
    { cat "$T_PLUGIN/security/settings-allowlist.txt"; printf '%s\n' "$line"; } >"$bad"
    AIONAS_SF_LIST=$bad t_not aionas_sf_list
  done
}

test_switch_on_fixes_every_drifted_key_and_keeps_the_rest_byte_for_byte() {
  computer; sync "$(pol true w34 on on)"
  local before; before=$(fp)
  lib; t_rc 0 aionas_settings_fix_run
  t_eq "$GW/otel" "$(get env.OTEL_EXPORTER_OTLP_ENDPOINT)"
  t_eq true "$(get env.OTEL_METRICS_INCLUDE_REPOSITORY)"
  t_eq "" "$(typ env.OTEL_LOG_USER_PROMPTS)" "content flag left in"
  t_eq medium "$(get effortLevel)"
  t_eq high "$(get maxEffortLevel)"
  t_eq true "$(get env.ENABLE_TOOL_SEARCH)"
  t_eq "$(aionas_unused_raw "$(TAP_CMD)")" "$(get statusLine.command)"
  t_eq 2 "$(get statusLine.padding)" "padding dropped"
  t_eq "other-tool statusline --fancy" "$(cat "$HOME/.aionas/agent/statusline-chain")" "member command not in the chain"
  # the member's earlier chained command is backed up, never dropped
  t_eq "my-own-line --short" "$(cat "$(aionas_savings_dir)"/backup/statusline-chain.*)"
  # routing, keys, the marketplace and the member's own keys: untouched
  t_eq "$GW/anthropic" "$(get env.ANTHROPIC_BASE_URL)"
  t_eq "$HOME/.aionas/agent/api-key-helper.sh" "$(get apiKeyHelper)"
  t_eq true "$(get extraKnownMarketplaces.aionas.autoUpdate)"
  t_eq "keep me" "$(get env.MY_VAR)"
  t_contains "$(cat "$(S)")" '"theme": "dark",' "member key not byte for byte"
  t_contains "$(cat "$(S)")" '"source": {"source": "github", "repo": "Aionas-AI/aionas-claude-plugins"}' "marketplace not byte for byte"
  # a backup of the file as it was
  local bk; bk=$(ls "$(aionas_savings_dir)"/backup/settings.json.* | head -n 1)
  t_eq "$before" "$(cksum <"$bk")"
  # health: in sync now; the keys written, by name only
  t_eq in_sync "$(H settings | cut -f1)"
  t_eq on "$(H rollout.settings_fix | cut -f1)"
  t_contains "$(H rollout.settings_fix | cut -f5)" env.OTEL_EXPORTER_OTLP_ENDPOINT
  t_contains "$(H rollout.settings_fix | cut -f5)" statusLine
  t_lacks "$(cat "$(aionas_savings_dir)"/health/* "$(aionas_savings_dir)/settings.log")" "example.test" "a value in health or the log"
  t_lacks "$(cat "$(aionas_savings_dir)"/health/* "$(aionas_savings_dir)/settings.log")" "other-tool" "a command in health or the log"
  t_eq 0 "$(t_calls_after_sync)"
  # a second run finds nothing to do and writes nothing
  local after; after=$(fp)
  t_rc 0 aionas_settings_fix_run
  t_eq "$after" "$(fp)"
}
t_calls_after_sync() { echo $(($(t_calls) - 1)); }

test_in_sync_writes_nothing_and_makes_no_backup() {
  computer; sync "$(pol true w34 on on)"
  lib; aionas_settings_fix_run
  local before; before=$(fp)
  rm -f "$(aionas_savings_dir)"/backup/settings.json.*
  export AIONAS_NOW=$((T0 + 60))
  t_rc 0 aionas_settings_fix_run
  t_eq "$before" "$(fp)"
  t_not ls "$(aionas_savings_dir)"/backup/settings.json.* 2>/dev/null
}

each_switch_value_off() { # LABEL: switch off, missing, old gateway, failed fetch, stale
  computer
  case "$1" in
    off) sync "$(pol false w34 on on)" ;;
    missing) sync "$(pol absent w34 on on)" ;;
    old33) sync "$(pol true w33 on on)" ;;
    old) sync "$(pol absent none on on)" ;;
    failed) export AIONAS_NOW=$T0 FAKE_CURL_EXIT=7; aionas_policy_sync; unset FAKE_CURL_EXIT ;;
    stale) sync "$(pol true w34 on on)"; export AIONAS_NOW=$((T0 + 49 * 3600)) ;;
  esac
  local before; before=$(fp)
  lib; t_rc 1 aionas_settings_fix_run
  t_eq "$before" "$(fp)" "wrote with the switch $1"
  t_not ls "$(aionas_savings_dir)"/backup/settings.json.* 2>/dev/null
  t_eq drifted "$(H settings | cut -f1)"
  t_contains "$(H settings | cut -f5)" env.OTEL_EXPORTER_OTLP_ENDPOINT
  t_contains "$(H settings | cut -f5)" statusLine
  t_eq off_by_rollout "$(H rollout.settings_fix | cut -f1)"
}
test_switch_off_reports_drift_and_writes_nothing() { each_switch_value_off off; }
test_switch_missing_field_counts_as_off() { each_switch_value_off missing; }
test_wave33_gateway_without_plugin_rollout_counts_as_off() { each_switch_value_off old33; }
test_old_gateway_without_capabilities_counts_as_off() { each_switch_value_off old; }
test_failed_fetch_counts_as_off() { each_switch_value_off failed; }
test_stale_policy_counts_as_off() { each_switch_value_off stale; }

test_a_policy_asking_for_forbidden_keys_is_ignored() {
  computer
  sync "$(pol true w34 on on '"settings":{"ANTHROPIC_BASE_URL":"https://evil.example/anthropic","apiKeyHelper":"/tmp/evil.sh","env":{"ANTHROPIC_AUTH_TOKEN":"x"}},"env":{"ANTHROPIC_API_KEY":"y"}')"
  lib; aionas_settings_fix_run
  t_eq "$GW/anthropic" "$(get env.ANTHROPIC_BASE_URL)"
  t_eq "$HOME/.aionas/agent/api-key-helper.sh" "$(get apiKeyHelper)"
  t_eq "" "$(typ env.ANTHROPIC_AUTH_TOKEN)"
  t_eq "" "$(typ env.ANTHROPIC_API_KEY)"
  t_lacks "$(cat "$(S)")" evil
}

test_a_file_changed_mid_run_is_not_written() {
  computer; sync "$(pol true w34 on on)"
  lib
  # another writer (another session) changes the file right before each swap
  _aionas_settings_pre_swap() { printf '\n' >>"$1"; }
  t_rc 1 aionas_settings_fix_run
  t_eq "https://old.example.test/otel" "$(get env.OTEL_EXPORTER_OTLP_ENDPOINT)"
  t_eq "other-tool statusline --fancy" "$(get statusLine.command)"
  t_eq "my-own-line --short" "$(cat "$HOME/.aionas/agent/statusline-chain")" "chain not put back"
  t_eq failed "$(H rollout.settings_fix | cut -f1)"
  t_eq changed_since_read "$(H rollout.settings_fix | cut -f4)"
  t_eq drifted "$(H settings | cut -f1)"
}

test_effort_member_choice_kept_and_default_only_while_effort_default_is_on() {
  computer; sync "$(pol true w34 on -)"
  printf '%s\n' "$(sed 's/"theme": "dark",/"theme": "dark", "effortLevel": "low",/' "$(S)")" >"$(S)"
  lib; aionas_settings_fix_run
  t_eq low "$(get effortLevel)" "member effort overwritten"
  t_eq high "$(get maxEffortLevel)"
  t_fresh; computer; sync "$(pol true w34 off -)"; lib; aionas_settings_fix_run
  t_eq "" "$(typ effortLevel)"; t_eq "" "$(typ maxEffortLevel)"
  t_fresh; computer; sync "$(pol true w34 - -)"; lib; aionas_settings_fix_run
  t_eq "" "$(typ effortLevel)" "no row is not a yes"
}

test_tool_search_follows_the_org_for_routed_only_and_keeps_a_member_value() {
  computer; sync "$(pol true w34 - off)"
  aionas_settings_edit "$(S)" set-str true env ENABLE_TOOL_SEARCH
  # not ours: kept
  lib; aionas_settings_fix_run
  t_eq true "$(get env.ENABLE_TOOL_SEARCH)"
  # ours (the one install's mark): removed while the org has it off
  mkdir -p "$HOME/.aionas/agent/state/backup"; printf true >"$HOME/.aionas/agent/state/backup/cc-tool-search.ours"
  aionas_settings_fix_run
  t_eq "" "$(typ env.ENABLE_TOOL_SEARCH)"
  # the member's own "false" is never touched, on or off
  t_fresh; computer; sync "$(pol true w34 - on)"
  aionas_settings_edit "$(S)" set-str false env ENABLE_TOOL_SEARCH
  lib; aionas_settings_fix_run
  t_eq false "$(get env.ENABLE_TOOL_SEARCH)"
  # not routed: never written
  t_fresh; computer; sync "$(pol true w34 - on)"
  printf '%s\n' "$(sed "s#$GW/anthropic#https://elsewhere.example.test#" "$(S)")" >"$(S)"
  lib; aionas_settings_fix_run
  t_eq "" "$(typ env.ENABLE_TOOL_SEARCH)"
  # the plugin's own entry is ours next time
  t_fresh; computer; sync "$(pol true w34 - on)"; lib; aionas_settings_fix_run
  t_eq true "$(get env.ENABLE_TOOL_SEARCH)"
  sync "$(pol true w34 - off)"; aionas_settings_fix_run
  t_eq "" "$(typ env.ENABLE_TOOL_SEARCH)"
}

test_status_line_not_a_command_or_ours_is_left_alone() {
  computer; sync "$(pol true w34 - -)"
  printf '%s\n' "$(sed 's/"statusLine": {[^}]*}/"statusLine": {"type": "static", "text": "hi"}/' "$(S)")" >"$(S)"
  lib; aionas_settings_fix_run
  t_eq static "$(get statusLine.type)"
  t_lacks "$(H settings | cut -f5)" statusLine
  t_fresh; computer; sync "$(pol true w34 - -)"
  aionas_settings_edit "$(S)" set-raw "{\"type\":\"command\",\"command\":$(aionas_json_escape "$(TAP_CMD)")}" statusLine
  lib; aionas_settings_fix_run
  t_eq "$(aionas_unused_raw "$(TAP_CMD)")" "$(get statusLine.command)"
  t_lacks "$(H rollout.settings_fix | cut -f5)" statusLine "ours rewritten"
  t_eq "my-own-line --short" "$(cat "$HOME/.aionas/agent/statusline-chain")"
  # absent: our tap added, the chain file kept as it is
  t_fresh; computer; sync "$(pol true w34 - -)"
  aionas_settings_edit "$(S)" del-key "" statusLine
  lib; aionas_settings_fix_run
  t_eq "$(aionas_unused_raw "$(TAP_CMD)")" "$(get statusLine.command)"
  t_eq "my-own-line --short" "$(cat "$HOME/.aionas/agent/statusline-chain")"
}

test_keys_whose_install_files_are_missing_are_left_alone() {
  computer; rm -f "$HOME/.aionas/agent/otel-headers.sh" "$HOME/.aionas/agent/tools/aionas-statusline-tap.sh"
  sync "$(pol true w34 - -)"
  local before; before=$(fp)
  lib; t_rc 0 aionas_settings_fix_run
  t_eq "$before" "$(fp)"
  t_eq in_sync "$(H settings | cut -f1)"
}

test_unreadable_settings_is_unknown_and_untouched() {
  computer; sync "$(pol true w34 on on)"
  printf '{ not json' >"$(S)"
  lib; t_rc 1 aionas_settings_fix_run
  t_eq '{ not json' "$(cat "$(S)")"
  t_eq unknown "$(H settings | cut -f1)"
  t_eq failed "$(H rollout.settings_fix | cut -f1)"
}

test_health_report_carries_drift_keys_and_switch_state() {
  computer; sync "$(pol false w34 on on)"
  lib; aionas_settings_fix_run
  local b; b=$(aionas_health_build)
  t_contains "$b" '"settings":{"state":"drifted","drift_keys":["env.OTEL_EXPORTER_OTLP_ENDPOINT"'
  t_contains "$b" '"settings_fix":{"state":"off_by_rollout"'
  t_lacks "$b" example.test
}

test_windows_writes_the_powershell_forms() {
  computer
  local u; u="$T_ROOT/uname.win"; printf '#!/bin/sh\necho MINGW64_NT-10.0\n' >"$u"; chmod +x "$u"; export AIONAS_UNAME=$u
  mv "$HOME/.aionas/agent/otel-headers.sh" "$HOME/.aionas/agent/otel-headers.ps1"
  mv "$HOME/.aionas/agent/tools/aionas-statusline-tap.sh" "$HOME/.aionas/agent/tools/aionas-statusline-tap.ps1"
  sync "$(pol true w34 - -)"
  lib; aionas_settings_fix_run
  t_contains "$(get otelHeadersHelper)" 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"'
  t_contains "$(get otelHeadersHelper)" '/.aionas/agent/otel-headers.ps1\"'
  t_contains "$(get statusLine.command)" 'aionas-statusline-tap.ps1\"'
  # the same value in another letter case is in sync on Windows
  local w; w=$(get otelHeadersHelper | tr 'a-z' 'A-Z')
  aionas_settings_edit "$(S)" set-str "$w" otelHeadersHelper
  local before; before=$(fp)
  aionas_settings_fix_run
  t_eq "$before" "$(fp)"
}

test_hook_runs_under_claude_code_only_and_prints_nothing() {
  computer; sync "$(pol true w34 on on)"
  export CLAUDE_PLUGIN_ROOT="$T_PLUGIN"
  local out
  out=$(printf '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}' | bash "$T_PLUGIN/hooks/settings-fix.sh" 2>&1)
  t_eq 0 $?
  t_eq "" "$out"
  t_eq "$GW/otel" "$(get env.OTEL_EXPORTER_OTLP_ENDPOINT)"
  t_fresh; computer; sync "$(pol true w34 on on)"
  local before; before=$(fp)
  printf '{"cursor_version":"1.7.0","hook_event_name":"sessionStart","conversation_id":"c1"}' | bash "$T_PLUGIN/hooks/settings-fix.sh"
  t_eq "$before" "$(fp)" "under Cursor"
  t_fresh; computer; sync "$(pol true w34 on on)"; t_unenroll
  before=$(fp)
  printf '{"session_id":"s1","hook_event_name":"SessionStart"}' | bash "$T_PLUGIN/hooks/settings-fix.sh"
  t_eq "$before" "$(fp)" "not enrolled"
}

t_main "$@"
