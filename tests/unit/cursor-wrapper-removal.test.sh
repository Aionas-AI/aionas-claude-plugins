#!/usr/bin/env bash
# hooks/cursor-wrapper-removal.sh + lib/cursor.sh: the one install's Cursor
# wrapper goes away, only behind its switch and only once the plugin itself has
# reached the gateway from Cursor (wave 34, lane P4, AIO-1144, W34-3, W34-12).
# Built from tests/fixtures/cursor-w34/hooks-*.json (hooks.json as the install
# writes it); no live Cursor was available (W34-14).
. "$(dirname "$0")/../lib/harness.sh"
unset CURSOR_VERSION CLAUDECODE
FIX="$T_REPO/tests/fixtures/cursor-w34"
FIXP="$T_REPO/tests/fixtures"
H="$T_PLUGIN/hooks"
T0=1792490400
SS='{"session_id":"s1","hook_event_name":"sessionStart","cursor_version":"3.23.23","conversation_id":"c1"}'
CCSS='{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'

HJ() { echo "$HOME/.cursor/hooks.json"; }
AG() { echo "$HOME/.aionas/agent"; }
MARK() { echo "$(aionas_savings_dir)/cursor-reached"; }
run() { printf '%s' "${1:-$SS}" | bash "$H/cursor-wrapper-removal.sh"; }

# setup [FIXTURE]: enrolled, the switch ON and fresh, the marker present, a
# hooks.json and the two wrapper scripts, as the one install leaves them.
setup() {
  t_enroll; export AIONAS_NOW=$T0 FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIXP/policy-w34.json"
  aionas_policy_sync
  mkdir -p "$HOME/.cursor"
  sed "s|__AGENT__|$(AG)|g" "$FIX/${1:-hooks-installer.json}" >"$(HJ)"
  printf '#!/bin/sh\nexit 0\n' >"$(AG)/cursor-hook.sh"; chmod 700 "$(AG)/cursor-hook.sh"
  printf '# ps1\n' >"$(AG)/cursor-hook.ps1"
  mkdir -p "$(aionas_savings_dir)"; printf '%s\n' "$T0" >"$(MARK)"
  CALLS0=$(t_calls)
}
gone() { [ ! -e "$(AG)/cursor-hook.sh" ] && [ ! -e "$(AG)/cursor-hook.ps1" ]; }
present() { [ -e "$(AG)/cursor-hook.sh" ] && [ -e "$(AG)/cursor-hook.ps1" ]; }
flat() { aionas_json_flatten "$(HJ)"; }
backups() { ls "$(aionas_savings_dir)/backup" 2>/dev/null | grep -c '^hooks.json\.'; }
HEALTH() { cat "$(aionas_savings_dir)/health/rollout.cursor_wrapper_removal" 2>/dev/null; }

# --- the switch and the marker --------------------------------------------------------

test_removes_our_entry_and_both_scripts_when_the_switch_is_on_and_the_marker_exists() {
  setup
  out=$(run 2>&1); t_eq "" "$out" "prints nothing"
  t_ok gone
  t_eq "$(printf '{\n  "version": 1,\n  "hooks": {\n    "stop": []\n  }\n}')" "$(cat "$(HJ)")"
  t_eq 1 "$(backups)" "a backup first"
  t_eq 0 "$(($(t_calls) - CALLS0))" "no network call"
}

test_switch_off_changes_nothing() {
  setup
  # policy-w34.json: leftover_cleanup is false; cursor_wrapper_removal true. Turn it off.
  sed 's/"cursor_wrapper_removal": true/"cursor_wrapper_removal": false/' "$FIXP/policy-w34.json" >"$T_ROOT/off.json"
  FAKE_CURL_BODY="$T_ROOT/off.json" aionas_policy_sync
  before=$(cat "$(HJ)")
  run
  t_ok present
  t_eq "$before" "$(cat "$(HJ)")"
  t_eq 0 "$(backups)"
}

test_the_switch_field_missing_or_the_gateway_old_changes_nothing() {
  setup
  rm -f "$(aionas_savings_dir)/policy.cache"
  run; t_ok present
  FAKE_CURL_BODY="$FIXP/policy.json" aionas_policy_sync # no capabilities, no rollout (an old gateway)
  run; t_ok present
  sed 's/"plugin_rollout", //' "$FIXP/policy-w34.json" >"$T_ROOT/nocap.json"
  FAKE_CURL_BODY="$T_ROOT/nocap.json" aionas_policy_sync
  run; t_ok present "rollout sent without the capability"
  sed 's/"rollout": {[^}]*},//' "$FIXP/policy-w34.json" >"$T_ROOT/norow.json"
  FAKE_CURL_BODY="$T_ROOT/norow.json" aionas_policy_sync
  run; t_ok present "no rollout field"
  t_eq 0 "$(backups)"
}

test_a_failed_fetch_keeps_the_last_good_answer_and_a_stale_one_is_off() {
  setup
  AIONAS_NOW=$((T0 + 172801)) run; t_ok present "older than 48 hours: off"
  AIONAS_NOW=$((T0 + 172800)) run; t_ok gone "48 hours is still fresh"
}

test_no_marker_means_the_wrapper_stays() {
  setup
  rm -f "$(MARK)"
  run; t_ok present
  t_eq 0 "$(backups)"
  : >"$(MARK)"; rm -f "$(MARK)"; mkdir "$(MARK)" # a folder is not the marker
  run; t_ok present
  rmdir "$(MARK)"; ln -s "$HOME/nowhere" "$(MARK)" # a link is not the marker
  run; t_ok present
}

test_not_enrolled_changes_nothing() {
  setup; t_unenroll
  run; t_ok present
}

test_claude_code_session_start_changes_nothing() {
  setup
  run "$CCSS"; t_ok present
  t_eq 0 "$(backups)"
}

# --- every other hook of the member stays ------------------------------------------------

test_the_members_own_hooks_and_every_other_byte_stay() {
  setup hooks-mixed.json
  run
  t_ok gone
  t_eq "$(printf '{
  "version": 1,
  "hooks": {
    "beforeSubmitPrompt": [
      {
        "command": "./audit/before.sh",
        "timeout": 5
      }
    ],
    "stop": [
      {
        "command": "./audit/after.sh"
      },
      {
        "command": "node /opt/team/notify.js --note \\"cursor-hook.sh is not ours\\"",
        "matcher": "x"
      }
    ],
    "afterFileEdit": [
      {
        "command": "./fmt.sh"
      }
    ]
  },
  "somethingElse": {
    "keep": [1, 2, 3]
  }
}')" "$(cat "$(HJ)")"
}

test_ours_first_in_a_compact_file_with_no_final_newline() {
  setup hooks-compact-first.json
  run
  t_ok gone
  t_eq '{"version":1,"hooks":{"stop":[{"command":"./keep.sh"}]}}' "$(cat "$(HJ)")"
  t_eq "}" "$(tail -c 1 "$(HJ)")" "still no final newline"
  t_eq "./keep.sh" "$(flat | aionas_json_get hooks.stop.0.command)"
}

test_a_file_with_only_other_hooks_is_left_as_it_is_and_the_scripts_still_go() {
  setup hooks-others-only.json
  before=$(cat "$(HJ)")
  run
  t_eq "$before" "$(cat "$(HJ)")"
  t_eq 0 "$(backups)" "nothing changed, no backup"
  t_ok gone "the install's scripts are leftovers once nothing points at them"
}

test_a_missing_hooks_file_removes_only_the_scripts() {
  setup
  rm -f "$(HJ)"
  run
  t_ok gone
  t_not test -e "$(HJ)"
}

test_windows_entry_with_a_drive_letter_is_matched_through_git_bash_paths() {
  setup hooks-windows.json
  # Git Bash spells the agent folder /c/Users/...; the install wrote C:/Users/... into hooks.json
  export AIONAS_AGENT_DIR=/c/Users/member/.aionas/agent AIONAS_SAVINGS_DIR="$HOME/sv"
  . "$T_PLUGIN/lib/cursor.sh"
  t_rc 0 aionas_cursor_hooks_remove "$(HJ)"
  t_eq '{
  "version": 1,
  "hooks": {
    "stop": [
      {
        "command": "./keep.sh"
      }
    ]
  }
}' "$(cat "$(HJ)")"
  t_rc 10 aionas_cursor_hooks_remove "$(HJ)"
}

# --- the shapes it will not touch ------------------------------------------------------------

test_invalid_json_is_left_alone_and_the_scripts_stay() {
  setup
  printf '{"hooks": {"stop": [ {"command": "/bin/sh %s/cursor-hook.sh"}' "$(AG)" >"$(HJ)"
  before=$(cat "$(HJ)")
  run
  t_eq "$before" "$(cat "$(HJ)")"
  t_ok present
  t_contains "$(HEALTH)" "failed"
  t_contains "$(HEALTH)" "hooks_unreadable"
}

test_our_script_named_outside_a_hook_command_is_left_alone() {
  setup hooks-odd-shape.json
  before=$(cat "$(HJ)")
  run
  t_eq "$before" "$(cat "$(HJ)")"
  t_ok present
  t_contains "$(HEALTH)" "hooks_unreadable"
}

test_a_file_changed_while_it_was_being_edited_is_not_overwritten() {
  setup
  . "$T_PLUGIN/lib/cursor.sh"
  _aionas_settings_pre_swap() { printf '%s' '{"version":1,"hooks":{"stop":[{"command":"./other-writer.sh"}]}}' >"$1"; }
  t_rc 1 aionas_cursor_hooks_remove "$(HJ)"
  t_eq '{"version":1,"hooks":{"stop":[{"command":"./other-writer.sh"}]}}' "$(cat "$(HJ)")" "the other writer's file stands"
  t_contains "$(cat "$(aionas_savings_dir)/settings.log")" changed_since_read
  ls "$(dirname "$(HJ)")" | grep -q aionas-tmp && t_fail "a temporary file was left"
  true
}

test_a_failed_write_keeps_the_scripts_and_names_the_code() {
  setup
  . "$T_PLUGIN/lib/cursor.sh"
  _aionas_settings_pre_swap() { printf '%s' '{"version":1,"hooks":{"stop":[{"command":"./other-writer.sh"}]}}' >"$1"; }
  t_rc 1 aionas_cursor_wrapper_remove
  t_ok present "hooks.json may still point at them"
  t_eq "$(printf 'failed\t-\t%s\thooks_not_written\t' "$T0")" "$(HEALTH)"
  # the next session, with nobody else writing: it works
  _aionas_settings_pre_swap() { :; }
  : >"$(HJ)"; sed "s|__AGENT__|$(AG)|g" "$FIX/hooks-installer.json" >"$(HJ)"
  t_rc 0 aionas_cursor_wrapper_remove
  t_ok gone
  t_contains "$(HEALTH)" "on"
}

test_a_symlinked_hooks_file_is_changed_at_its_target() {
  setup
  mv "$(HJ)" "$HOME/real-hooks.json"; ln -s "$HOME/real-hooks.json" "$(HJ)"
  run
  t_ok test -L "$(HJ)"
  t_contains "$(cat "$HOME/real-hooks.json")" '"stop": []'
  t_ok gone
}

test_the_file_mode_is_kept() {
  setup
  chmod 640 "$(HJ)"
  run
  t_eq 640 "$(t_mode "$(HJ)")"
}

# --- counted and named in health ----------------------------------------------------------------

test_the_removal_is_counted_and_named_for_the_health_report() {
  setup
  run
  t_eq 1 "$(cat "$(aionas_savings_dir)/counters/cursor_wrapper_removed")"
  t_eq "$(printf 'on\t-\t%s\t-\thooks.json,cursor-hook.sh,cursor-hook.ps1' "$T0")" "$(HEALTH)"
  # only key names of the file are logged, never a value
  local log; log=$(cat "$(aionas_savings_dir)/settings.log")
  t_contains "$log" "del-hook"
  t_lacks "$log" "cursor-hook.sh'"
  t_lacks "$log" "/bin/sh"
}

test_a_second_run_does_nothing_and_keeps_the_record() {
  setup
  run
  rec=$(HEALTH)
  AIONAS_NOW=$((T0 + 60)) run
  t_eq "$rec" "$(HEALTH)"
  t_eq 1 "$(cat "$(aionas_savings_dir)/counters/cursor_wrapper_removed")"
  t_eq 1 "$(backups)"
}

test_only_two_exact_names_are_removed_never_a_folder() {
  setup
  mkdir -p "$(AG)/cursor-hook.sh.d" "$(AG)/tools"
  : >"$(AG)/cursor-hook.sh.d/x"; : >"$(AG)/cursor-hook.sh.bak"; : >"$(AG)/tools/aionas-cursor-hooks-reporter.sh"
  run
  t_ok gone
  t_ok test -e "$(AG)/cursor-hook.sh.d/x"
  t_ok test -e "$(AG)/cursor-hook.sh.bak"
  t_ok test -e "$(AG)/tools/aionas-cursor-hooks-reporter.sh"
  t_ok test -e "$(AG)/credential"
}

test_the_hook_source_has_no_recursive_delete() {
  local f
  for f in "$H/cursor-wrapper-removal.sh" "$H/cursor-report.sh" "$T_PLUGIN/lib/cursor.sh"; do
    t_lacks "$(grep -v '^ *#' "$f")" 'rm -rf'
    t_lacks "$(grep -v '^ *#' "$f")" 'rm -r '
    t_lacks "$(grep -v '^ *#' "$f")" 'find '
  done
}

t_main "$@"
