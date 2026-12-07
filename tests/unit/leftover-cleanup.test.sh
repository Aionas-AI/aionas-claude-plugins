#!/usr/bin/env bash
# AIO-1143 (wave 34): hooks/leftover-cleanup.sh. Leftovers of earlier installs
# go only behind the leftover_cleanup switch, only with the install's own marker,
# one named file at a time. Every check is on the files in a temporary HOME.
. "$(dirname "$0")/../lib/harness.sh"
H="$T_PLUGIN/hooks"
FIX="$T_REPO/tests/fixtures"
T0=1792490400 # 2026-10-20T10:00:00Z
CC_START='{"session_id":"cc-1","hook_event_name":"SessionStart","source":"startup","cwd":"/tmp"}'

agent() { echo "$HOME/.aionas/agent"; }
sdir() { aionas_savings_dir; }
cdir() { echo "$HOME/.claude"; }
backup() { echo "$(agent)/state/backup"; }
run() { printf "%s" "$CC_START" | bash "$H/leftover-cleanup.sh"; }
health() { cat "$(sdir)/health/rollout.leftover_cleanup" 2>/dev/null; }
items() { health | cut -f5; }
state() { health | cut -f1; }

fake_darwin() {
  local f; f=$(mktemp "$T_ROOT/uname.XXXXXX")
  printf '#!/bin/sh\ncase "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac\n' >"$f"; chmod 755 "$f"; export AIONAS_UNAME="$f"
  local l; l=$(mktemp "$T_ROOT/launchctl.XXXXXX")
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/launchctl.log"\n' "$HOME" >"$l"; chmod 755 "$l"; export AIONAS_LAUNCHCTL="$l"
}
# switch VALUE: the last good policy answer says leftover_cleanup is VALUE (true|false|missing|old).
switch() {
  export AIONAS_NOW=$T0 FAKE_CURL_STATUS=200
  local f; f=$(mktemp "$T_ROOT/pol.XXXXXX")
  case "$1" in
    true | false) sed "s/\"leftover_cleanup\": [a-z]*/\"leftover_cleanup\": $1/" "$FIX/policy-w34.json" >"$f" ;;
    missing) sed 's/"leftover_cleanup": [a-z]*,//' "$FIX/policy-w34.json" >"$f" ;;
    old) cp "$FIX/policy.json" "$f" ;;
  esac
  FAKE_CURL_BODY="$f" aionas_policy_sync
}
prepare() { t_enroll; export AIONAS_NOW=$T0; unset CLAUDE_PLUGIN_ROOT CURSOR_VERSION CLAUDECODE; }

has() { test "$1" "$2" || t_fail "${3:-expected}: $1 $2"; }
hasnt() { if test "$1" "$2"; then t_fail "${3:-unexpected}: $1 $2"; fi; }

# --- the leftovers ------------------------------------------------------------
mk_plists() {
  mkdir -p "$HOME/Library/LaunchAgents"
  printf '<plist><dict><key>Label</key><string>ai.aionas.cc-usage-poll</string></dict></plist>\n' >"$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist"
  printf '<plist><dict><key>Label</key><string>ai.aionas.cc-usage-poll.pre-reset-check</string></dict></plist>\n' >"$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.pre-reset-check.plist"
}
mk_poller() {
  mkdir -p "$(cdir)/cc-usage-poll"
  local n; for n in cc_usage_poll.py statusline_tap.sh poll.log gateway_virtual_key; do printf 'x\n' >"$(cdir)/cc-usage-poll/$n"; done
}
mk_skills() { # a copy the install placed, with its marker
  mkdir -p "$(cdir)/skills/aionas-savings/commands" "$(backup)" "$HOME/plugin-root"
  printf 'a\n' >"$(cdir)/skills/aionas-savings/README.md"; printf 'b\n' >"$(cdir)/skills/aionas-savings/commands/x.md"
  printf 'dir\t%s\nparent\tno\nfile\tREADME.md\nfile\tcommands/x.md\n' "$(cdir)/skills/aionas-savings" >"$(backup)/cc-savings-skills.ours"
  export CLAUDE_PLUGIN_ROOT="$HOME/plugin-root"
}
mk_pins() { # settings with the two pins and the install's marker (effort had a previous value, sub-agent had none)
  mkdir -p "$(cdir)" "$(backup)"
  printf '{\n  "apiKeyHelper": "/h/api-key-helper.sh",\n  "env": {"ANTHROPIC_BASE_URL": "https://gw.example.test", "CLAUDE_CODE_EFFORT_LEVEL": "medium", "CLAUDE_CODE_SUBAGENT_MODEL": "haiku", "KEEP": "1"}\n}\n' >"$(cdir)/settings.json"
  printf '{"version":1,"keys":{"env.CLAUDE_CODE_EFFORT_LEVEL":{"ours":"medium","prev":"high"},"env.CLAUDE_CODE_SUBAGENT_MODEL":{"ours":"haiku"}},"parents":[]}\n' >"$(backup)/cc-savings.ours"
}
mk_prev() {
  mkdir -p "$(agent)/tools" "$(sdir)"
  printf 'old\n' >"$(agent)/tools/aionas-plan-usage.sh.prev"
  printf '2026-10-18\n' >"$(sdir)/script-refresh.prevday"
}
mk_all() { fake_darwin; mk_plists; mk_poller; mk_skills; mk_pins; mk_prev; }

test_aio1143_switch_on_removes_every_marked_leftover_and_names_them() {
  prepare; mk_all; switch true
  local calls0; calls0=$(t_calls)
  out=$(run); t_rc 0 run; t_eq "" "$out" "prints nothing"
  hasnt -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist"
  hasnt -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.pre-reset-check.plist"
  t_contains "$(cat "$HOME/launchctl.log")" "bootout gui/" "unloaded first"
  hasnt -e "$(cdir)/cc-usage-poll" "folder gone once empty"
  hasnt -e "$(cdir)/skills/aionas-savings"
  hasnt -e "$(backup)/cc-savings-skills.ours"
  hasnt -e "$(agent)/tools/aionas-plan-usage.sh.prev"
  t_eq on "$(state)"
  t_eq "launchd.cc-usage-poll,launchd.cc-usage-poll.pre-reset-check,cc-usage-poll_files,skills_copy,pin.effort,pin.subagent,prev.aionas-plan-usage.sh" "$(items)" "every removal named"
  t_eq 1 "$(cat "$(sdir)/counters/leftover_removed.skills_copy")" "counted locally"
  t_eq "$calls0" "$(t_calls)" "nothing is sent by the hook"
}

test_aio1143_switch_off_removes_nothing_and_lists_what_it_would() {
  prepare; mk_all
  local v
  for v in false missing old; do
    switch $v
    run
    has -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist" "$v"
    has -f "$(cdir)/cc-usage-poll/poll.log" "$v"
    has -f "$(cdir)/skills/aionas-savings/README.md" "$v"
    has -f "$(agent)/tools/aionas-plan-usage.sh.prev" "$v"
    t_contains "$(cat "$(cdir)/settings.json")" '"CLAUDE_CODE_EFFORT_LEVEL": "medium"' "$v"
    t_eq off_by_rollout "$(state)" "$v"
    t_eq "launchd.cc-usage-poll,launchd.cc-usage-poll.pre-reset-check,cc-usage-poll_files,skills_copy,pin.effort,pin.subagent,prev.aionas-plan-usage.sh" "$(items)" "would-remove names ($v)"
    t_eq "" "$(cat "$HOME/launchctl.log" 2>/dev/null)" "nothing unloaded ($v)"
  done
}

test_aio1143_a_stale_policy_a_failed_fetch_and_no_enrollment_remove_nothing() {
  prepare; mk_all; switch true
  AIONAS_NOW=$((T0 + 172801)) run
  has -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist" "cache older than 48 h = off"
  t_eq off_by_rollout "$(state)"
  FAKE_CURL_EXIT=28 aionas_policy_sync; AIONAS_NOW=$((T0 + 100)) run
  hasnt -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist" "a failed fetch keeps the last good answer (still fresh)"
  prepare; mk_all; switch true; t_unenroll; run
  has -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist" "not enrolled"
}

test_aio1143_a_switch_turned_off_stops_at_the_next_fetch_and_undoes_nothing() {
  prepare; mk_all; switch true; run
  hasnt -e "$(cdir)/cc-usage-poll"
  mk_poller; switch false; run
  has -f "$(cdir)/cc-usage-poll/poll.log" "off again: a new leftover stays"
  hasnt -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist" "nothing is put back"
}

test_aio1143_nothing_is_touched_without_its_marker() {
  prepare; fake_darwin; switch true
  # launchd: plist without the label; poller folder without the poller's own files; skills copy without a marker; pins without a marker; fresh .prev
  mkdir -p "$HOME/Library/LaunchAgents"
  printf '<plist>someone else</plist>\n' >"$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist"
  mkdir -p "$(cdir)/cc-usage-poll"; printf 'x\n' >"$(cdir)/cc-usage-poll/poll.log"
  mkdir -p "$(cdir)/skills/aionas-savings"; printf 'mine\n' >"$(cdir)/skills/aionas-savings/README.md"; export CLAUDE_PLUGIN_ROOT="$HOME"
  mkdir -p "$(cdir)"; printf '{"env":{"CLAUDE_CODE_EFFORT_LEVEL":"medium"}}\n' >"$(cdir)/settings.json"
  mkdir -p "$(agent)/tools" "$(sdir)"; printf 'p\n' >"$(agent)/tools/aionas-plan-usage.sh.prev"; printf '2026-10-20\n' >"$(sdir)/script-refresh.prevday"
  run
  has -f "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist"
  has -f "$(cdir)/cc-usage-poll/poll.log"
  has -f "$(cdir)/skills/aionas-savings/README.md"
  t_contains "$(cat "$(cdir)/settings.json")" CLAUDE_CODE_EFFORT_LEVEL
  has -f "$(agent)/tools/aionas-plan-usage.sh.prev" "today's .prev is not stale"
  t_eq "" "$(items)"
}

test_aio1143_absent_leftovers_change_nothing() {
  prepare; fake_darwin; switch true
  run
  hasnt -e "$(sdir)/health/rollout.leftover_cleanup" "nothing found with the switch on: nothing to report"
  t_eq "" "$(ls -A "$HOME/.claude" 2>/dev/null)" "no folder was created"
}

test_aio1143_the_skills_copy_goes_only_while_the_marketplace_plugin_is_active() {
  prepare; fake_darwin; mk_skills; switch true
  unset CLAUDE_PLUGIN_ROOT
  run
  has -f "$(cdir)/skills/aionas-savings/README.md" "no plugin root: not active"
  CLAUDE_PLUGIN_ROOT="$(cdir)/skills/aionas-savings" run
  has -f "$(cdir)/skills/aionas-savings/README.md" "a hook running out of the copy itself: the copy stays"
  CLAUDE_PLUGIN_ROOT="$HOME/plugin-root" run
  hasnt -e "$(cdir)/skills/aionas-savings"
}

test_aio1143_a_file_the_member_added_to_the_skills_copy_stays_with_its_folder() {
  prepare; fake_darwin; mk_skills; switch true
  printf 'mine\n' >"$(cdir)/skills/aionas-savings/my-notes.md"
  run
  hasnt -e "$(cdir)/skills/aionas-savings/README.md"
  has -f "$(cdir)/skills/aionas-savings/my-notes.md"
}

test_aio1143_a_marker_with_an_unsafe_file_name_never_leaves_the_copy() {
  prepare; fake_darwin; mk_skills; switch true
  printf 'outside\n' >"$HOME/outside.txt"
  printf 'file\t../../outside.txt\nfile\t/etc/hosts\n' >>"$(backup)/cc-savings-skills.ours"
  run
  has -f "$HOME/outside.txt"
  hasnt -e "$(cdir)/skills/aionas-savings/README.md"
}

test_aio1143_pins_return_prev_or_go_and_only_while_the_value_is_ours() {
  prepare; fake_darwin; mk_pins; switch true
  run
  local s; s=$(cat "$(cdir)/settings.json")
  t_contains "$s" '"CLAUDE_CODE_EFFORT_LEVEL": "high"' "prev comes back"
  t_lacks "$s" CLAUDE_CODE_SUBAGENT_MODEL "no prev: the key goes"
  t_contains "$s" '"KEEP": "1"' "other keys untouched"
  t_contains "$s" '"apiKeyHelper": "/h/api-key-helper.sh"' "apiKeyHelper untouched"
  t_contains "$s" '"ANTHROPIC_BASE_URL": "https://gw.example.test"' "base url untouched"
  t_lacks "$(cat "$(backup)/cc-savings.ours")" CLAUDE_CODE_EFFORT_LEVEL "entry leaves the marker"
  has -f "$(sdir)/backup/settings.json.$T0" "a backup was kept"
  t_eq "pin.effort,pin.subagent" "$(items)"
  # the member changed a value since: theirs, left alone
  mk_pins; sed -i.bak 's/"CLAUDE_CODE_SUBAGENT_MODEL": "haiku"/"CLAUDE_CODE_SUBAGENT_MODEL": "opus"/' "$(cdir)/settings.json"; rm -f "$(cdir)/settings.json.bak"
  AIONAS_NOW=$((T0 + 60)) run
  t_contains "$(cat "$(cdir)/settings.json")" '"CLAUDE_CODE_SUBAGENT_MODEL": "opus"' "a value of their own stays"
}

test_aio1143_settings_guard_a_file_changed_while_cleaning_is_left_as_it_is() {
  prepare; fake_darwin; mk_pins; switch true
  # a second run right after the first finds nothing to do and leaves the bytes alone
  run; local a; a=$(cat "$(cdir)/settings.json")
  AIONAS_NOW=$((T0 + 5)) run
  t_eq "$a" "$(cat "$(cdir)/settings.json")"
}

test_aio1143_the_poller_folder_keeps_a_file_the_member_added() {
  prepare; fake_darwin; mk_poller; printf 'mine\n' >"$(cdir)/cc-usage-poll/notes.txt"; switch true
  run
  hasnt -e "$(cdir)/cc-usage-poll/cc_usage_poll.py"
  hasnt -e "$(cdir)/cc-usage-poll/gateway_virtual_key"
  has -f "$(cdir)/cc-usage-poll/notes.txt"
}

test_aio1143_a_symlink_is_never_followed_or_removed_as_a_leftover() {
  prepare; fake_darwin; switch true
  mkdir -p "$(cdir)/cc-usage-poll"; printf 'x\n' >"$(cdir)/cc-usage-poll/cc_usage_poll.py"
  printf 'precious\n' >"$HOME/target"; ln -s "$HOME/target" "$(cdir)/cc-usage-poll/poll.log"
  run
  hasnt -e "$(cdir)/cc-usage-poll/cc_usage_poll.py"
  has -L "$(cdir)/cc-usage-poll/poll.log"
  t_eq precious "$(cat "$HOME/target")"
}

test_aio1143_no_launchd_agents_are_looked_at_off_macos() {
  prepare; mk_plists; switch true
  local f; f=$(mktemp "$T_ROOT/uname.XXXXXX"); printf '#!/bin/sh\ncase "$1" in -s) echo Linux ;; -m) echo x86_64 ;; esac\n' >"$f"; chmod 755 "$f"; export AIONAS_UNAME="$f"
  run
  has -f "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist"
}

test_aio1143_cursor_does_nothing() {
  prepare; mk_all; switch true
  printf '%s' "$(cat "$FIX/cursor/session-start.json")" | bash "$H/leftover-cleanup.sh"
  has -e "$HOME/Library/LaunchAgents/ai.aionas.cc-usage-poll.plist"
}

test_aio1143_the_code_has_no_recursive_delete_and_no_network() {
  local f
  for f in "$H/leftover-cleanup.sh" "$T_PLUGIN/lib/leftovers.sh"; do
    t_not grep -Eq 'rm +(-[a-zA-Z]*[rR]|--recursive)|find .*-delete|git clean|rmtree' <(grep -vE '^[[:space:]]*#' "$f")
    t_not grep -Eq '(^|[^A-Za-z_])(curl|wget)|aionas_http' <(grep -vE '^[[:space:]]*#' "$f")
  done
}

t_main "$@"
