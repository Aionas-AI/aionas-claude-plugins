#!/usr/bin/env bash
# hooks/inventory-sync.sh + lib/inventory.sh: the installed-tools list, sent when
# it changes (AIO-1141, wave 34 P3b). Hermetic: a fake PATH, fake apps folder,
# fake uname; the real machine's tools are never looked at.
. "$(dirname "$0")/../lib/harness.sh"

HOOK="$T_PLUGIN/hooks/inventory-sync.sh"
FIX="$T_REPO/tests/fixtures/inventory"
T0=1792490400 # 2026-10-20T10:00:00Z
DAY=86400

setup() { # [os]
  t_fresh
  t_enroll
  export AIONAS_NOW=$T0
  BIN=$(mktemp -d "$T_ROOT/bin.XXXXXX"); APPS=$(mktemp -d "$T_ROOT/apps.XXXXXX")
  LROOT=$(mktemp -d "$T_ROOT/lroot.XXXXXX"); LAD=$(mktemp -d "$T_ROOT/lad.XXXXXX")
  UB=$(mktemp -d "$T_ROOT/uname.XXXXXX")
  case "${1:-darwin}" in darwin) u=Darwin ;; linux) u=Linux ;; windows) u=MINGW64_NT-10.0 ;; esac
  printf '#!/bin/sh\necho %s\n' "$u" >"$UB/uname"; chmod +x "$UB/uname"
  export AIONAS_UNAME="$UB/uname" AIONAS_INV_APPS_DIR=$APPS AIONAS_INV_LINUX_ROOT=$LROOT \
    AIONAS_INV_LOCALAPPDATA=$LAD AIONAS_INV_EXTRA_PATH="" AIONAS_INV_PROGRAMFILES=$LAD/pf
  export PATH="$BIN:/usr/bin:/bin"
  unset AIONAS_INV_FAIL CLAUDE_CONFIG_DIR CODEX_HOME
  mkdir -p "$(aionas_savings_dir)"
}
tool() { printf '#!/bin/sh\n' >"$BIN/$1"; chmod +x "$BIN/$1"; }
run() { bash "$HOOK" <<<'{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'; }
body() { t_call "${1:-1}" body; }
inst() { mkdir -p "$HOME/.aionas/agent"; cp "$FIX/installer-inventory.json" "$HOME/.aionas/agent/inventory.json"; }
put() { mkdir -p "$(dirname "$2")"; cp "$FIX/$1" "$2"; }
line() { printf '%s\n' "$1" | grep -o "{\"tool_id\":\"$2\"[^}]*}"; }


test_first_run_posts_exactly_once_with_the_closed_fields() {
  setup; tool claude; mkdir -p "$APPS/Cursor.app"; put claude.json "$HOME/.claude.json"
  run
  t_eq 1 "$(t_calls)"
  t_eq POST "$(t_call 1 method)"
  t_eq https://gw.example.test/enroll/v1/inventory "$(t_call 1 url)"
  local b; b=$(body)
  t_contains "$b" '{"tools":['
  t_eq '{"tool_id":"claude_code","present":true,"billing_mode":"subscription","source":"measured","isMeasurement":true}' "$(line "$b" claude_code)"
  t_eq '{"tool_id":"cursor","present":true,"billing_mode":"unknown","source":"measured","isMeasurement":true}' "$(line "$b" cursor)"
  t_eq '{"tool_id":"codex","present":false,"billing_mode":"none","source":"measured","isMeasurement":true}' "$(line "$b" codex)"
  t_eq 12 "$(printf '%s' "$b" | grep -o '"tool_id"' | wc -l | tr -d ' ')"
  t_lacks "$b" CANARY; t_lacks "$b" "$HOME"
  t_lacks "$b" collector_version "no stamp known: omitted"
  t_eq 1 "$(grep -c . "$(aionas_savings_dir)/health/last_sent.inventory")"
}

test_no_change_is_no_post_the_same_day_and_the_next() {
  setup; tool claude; run
  t_eq 1 "$(t_calls)"
  run; t_eq 1 "$(t_calls)" "same day: not even a detection"
  AIONAS_NOW=$((T0 + DAY)) run; t_eq 1 "$(t_calls)" "next day, same list: no post"
  AIONAS_NOW=$((T0 + DAY)) run; t_eq 1 "$(t_calls)"
}

test_the_first_run_compares_with_the_installs_own_list() {
  setup; inst
  tool claude; mkdir -p "$APPS/Cursor.app"; put claude.json "$HOME/.claude.json"
  run
  t_eq 0 "$(t_calls)" "the install already reported exactly this list"
  t_eq "$T0" "$T0" ; t_ok test -f "$(aionas_savings_dir)/inventory.day"
}

test_a_tool_installed_later_is_posted_and_a_declared_answer_is_kept() {
  setup; inst
  tool claude; mkdir -p "$APPS/Cursor.app"; put claude.json "$HOME/.claude.json"
  run; t_eq 0 "$(t_calls)"
  tool codex; put codex-auth-chatgpt.json "$HOME/.codex/auth.json"
  AIONAS_NOW=$((T0 + DAY)) run
  t_eq 1 "$(t_calls)"
  local b; b=$(body)
  t_eq '{"tool_id":"codex","present":true,"billing_mode":"subscription","source":"measured","isMeasurement":true}' "$(line "$b" codex)"
  t_eq '{"tool_id":"cursor","present":true,"billing_mode":"seat","source":"declared","isMeasurement":false}' "$(line "$b" cursor)" "the install's declared answer is kept, nothing is asked"
  t_lacks "$b" CANARY
  AIONAS_NOW=$((T0 + 2 * DAY)) run
  t_eq 1 "$(t_calls)" "now it is the last one sent"
}

test_billing_is_read_from_the_same_fields_as_the_install() {
  setup; tool claude; tool codex; tool gemini
  put claude-team.json "$HOME/.claude.json"
  put codex-auth-apikey.json "$HOME/.codex/auth.json"
  put gemini-settings.json "$HOME/.gemini/settings.json"
  run; local b; b=$(body)
  t_contains "$(line "$b" claude_code)" '"billing_mode":"seat"'
  t_contains "$(line "$b" codex)" '"billing_mode":"api_key"'
  t_contains "$(line "$b" gemini_cli)" '"billing_mode":"subscription"'
  t_lacks "$b" CANARY
}

test_an_aionas_route_is_gateway_and_an_own_key_is_api_key() {
  setup; tool claude; tool codex
  put settings-gateway.json "$HOME/.claude/settings.json"; put claude.json "$HOME/.claude.json"
  put codex-config-gateway.toml "$HOME/.codex/config.toml"; put codex-auth-chatgpt.json "$HOME/.codex/auth.json"
  run; local b; b=$(body)
  t_contains "$(line "$b" claude_code)" '"billing_mode":"gateway"'
  t_contains "$(line "$b" codex)" '"billing_mode":"gateway"'
  setup; tool claude; put settings-apikey.json "$HOME/.claude/settings.json"
  run; t_contains "$(line "$(body)" claude_code)" '"billing_mode":"api_key"'
  t_lacks "$(body)" CANARY
}

test_a_billing_the_files_cannot_tell_is_sent_as_unknown() {
  setup; tool claude; tool codex
  run; local b; b=$(body)
  t_contains "$(line "$b" claude_code)" '"billing_mode":"unknown"'
  t_contains "$(line "$b" codex)" '"billing_mode":"unknown"'
}

test_detection_failure_is_counted_and_nothing_is_sent() {
  setup; tool claude
  AIONAS_INV_FAIL=cursor run; t_rc 0 env AIONAS_INV_FAIL=cursor bash "$HOOK" <<<'{}'
  t_eq 0 "$(t_calls)" "a partial list is never sent as complete"
  t_eq 2 "$(cat "$(aionas_savings_dir)/counters/inventory_detect_failed")"
  t_not test -f "$(aionas_savings_dir)/inventory.day"
  run; t_eq 1 "$(t_calls)" "the next run, working again, sends the whole list"
  t_eq 12 "$(body | grep -o '"tool_id"' | wc -l | tr -d ' ')"
}

test_a_failed_send_is_retried_at_the_next_session() {
  setup; tool claude
  FAKE_CURL_STATUS=503 run
  t_eq 1 "$(t_calls)"
  t_not test -f "$(aionas_savings_dir)/inventory.last"
  run; t_eq 2 "$(t_calls)" "no state was written"
  run; t_eq 2 "$(t_calls)"
}

test_a_tool_that_is_not_found_once_is_kept_until_it_is_missing_twice() {
  setup; tool claude; tool codex; run
  t_contains "$(line "$(body 1)" codex)" '"present":true'
  rm -f "$BIN/codex"
  AIONAS_NOW=$((T0 + DAY)) run; t_eq 1 "$(t_calls)" "one miss (a short PATH) is not an uninstall"
  AIONAS_NOW=$((T0 + 2 * DAY)) run; t_eq 2 "$(t_calls)"
  t_contains "$(line "$(body 2)" codex)" '"present":false,"billing_mode":"none"'
  tool codex
  AIONAS_NOW=$((T0 + 3 * DAY)) run; t_eq 3 "$(t_calls)" "a new tool shows the same day"
}

test_claude_desktop_needs_its_own_bundle_and_is_not_reported_on_linux() {
  setup; mkdir -p "$APPS/Claude.app/Contents" "$APPS/ChatGPT.app/Contents"
  cp "$FIX/Info-desktop.plist" "$APPS/Claude.app/Contents/Info.plist"
  cp "$FIX/Info-chat.plist" "$APPS/ChatGPT.app/Contents/Info.plist"
  run; local b; b=$(body)
  t_contains "$(line "$b" claude_desktop)" '"present":true'
  t_contains "$(line "$b" codex)" '"present":false' "ChatGPT chat app is not Codex"
  cp "$FIX/Info-codex.plist" "$APPS/ChatGPT.app/Contents/Info.plist"
  AIONAS_NOW=$((T0 + DAY)) run; t_contains "$(line "$(body 2)" codex)" '"present":true'
  setup linux; mkdir -p "$APPS/Claude.app/Contents"; cp "$FIX/Info-desktop.plist" "$APPS/Claude.app/Contents/Info.plist"
  run; b=$(body)
  t_eq 11 "$(printf '%s' "$b" | grep -o '"tool_id"' | wc -l | tr -d ' ')"
  t_lacks "$b" claude_desktop
}

test_linux_presence_rules() {
  setup linux
  mkdir -p "$LROOT/usr/share/code/resources/app/extensions/copilot-chat" "$LROOT/opt/cursor"; : >"$LROOT/opt/cursor/cursor"
  mkdir -p "$HOME/.vscode-server/extensions/anthropic.claude-code-2.0.0"
  run; local b; b=$(body)
  t_contains "$(line "$b" vscode_copilot)" '"present":true'
  t_contains "$(line "$b" cursor)" '"present":true'
  t_contains "$(line "$b" claude_code)" '"present":true' "the VS Code extension counts"
  t_contains "$(line "$b" windsurf)" '"present":false'
}

test_windows_git_bash_presence_rules() {
  setup windows
  mkdir -p "$LAD/Programs/cursor" "$LAD/Claude-3p" "$LAD/pf/Microsoft VS Code/abc123/resources/app/extensions/copilot"
  printf x >"$LAD/Programs/cursor/Cursor.exe"
  printf '#!/bin/sh\n' >"$BIN/gemini.cmd"; chmod +x "$BIN/gemini.cmd"
  run; local b; b=$(body)
  t_contains "$(line "$b" cursor)" '"present":true'
  t_contains "$(line "$b" claude_desktop)" '"present":true'
  t_contains "$(line "$b" vscode_copilot)" '"present":true'
  t_contains "$(line "$b" gemini_cli)" '"present":true' "an npm .cmd shim counts"
  t_contains "$(line "$b" windsurf)" '"present":false'
}

test_the_collector_stamp_is_sent_only_when_known() {
  setup; tool claude
  mkdir -p "$(aionas_savings_dir)/health"
  printf 'ok\tv0.34.0-abc1234\t100\t-\t\n' >"$(aionas_savings_dir)/health/component.collector"
  run; t_contains "$(body)" '"collector_version":"v0.34.0-abc1234"}'
}

test_not_enrolled_sends_nothing_and_a_gateway_without_capabilities_still_works() {
  setup; tool claude; t_unenroll; run; t_eq 0 "$(t_calls)"
  t_enroll; rm -f "$(aionas_savings_dir)/policy.cache"; run; t_eq 1 "$(t_calls)" "no capability is needed: the route exists since wave 19"
}

test_the_probe_child_and_cursor_payload_do_not_break_the_hook() {
  setup; tool claude
  AIONAS_USAGE_PROBE=1 bash "$HOOK" <<<'{}'; t_eq 0 "$(t_calls)"
  bash "$HOOK" <<<'{"hook_event_name":"sessionStart","cursor_version":"1.7.2"}'; t_eq 1 "$(t_calls)" "the list is per computer: any app's session may send it"
}

t_main "$@"
