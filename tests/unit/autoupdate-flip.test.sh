#!/usr/bin/env bash
# lib/settings-fix.sh aionas_autoupdate_flip_run: the plugin turns its own
# silent auto-update off (AIO-1146 additions point 1; W34-2, W34-3, W34-8).
# Only extraKnownMarketplaces.aionas.autoUpdate, only behind auto_update_off
# AND a passed update-button self-check on this computer; source and ref are
# never touched; a switch turned off later undoes nothing.
. "$(dirname "$0")/../lib/harness.sh"
T0=1796724000 # 2026-12-08T10:00:00Z

S() { echo "$HOME/.claude/settings.json"; }
H() { cat "$(aionas_savings_dir)/health/$1" 2>/dev/null; }
get() { aionas_json_flatten "$(S)" | aionas_json_get "$1"; }
fp() { cksum <"$(S)"; }
lib() { . "$T_PLUGIN/lib/settings-fix.sh"; }

# pol SWITCH CAPS: SWITCH true|false|absent (rollout.auto_update_off), CAPS w34|none
pol() {
  local f ro="" caps=""
  f=$(mktemp "$T_ROOT/pol.XXXXXX")
  [ "$2" = w34 ] && caps='"counters_client","requests_client","plugin_rollout","health_report","override_repository"'
  case "$1" in
    true | false) ro=",\"rollout\":{\"settings_fix\":false,\"leftover_cleanup\":false,\"cursor_wrapper_removal\":false,\"auto_update_off\":$1}" ;;
  esac
  printf '{"methods":[{"method_id":"handoff","state":"on","required":false,"self_override_allowed":true,"self_release_allowed":true,"source_scope":"default","released":false}],"overrides":[],"capabilities":[%s]%s}\n' "$caps" "$ro" >"$f"
  echo "$f"
}
sync() {
  export AIONAS_NOW=${AIONAS_NOW:-$T0} FAKE_CURL_STATUS=200 FAKE_CURL_BODY=$1
  t_rc 0 aionas_policy_sync
  unset FAKE_CURL_BODY
}

# button_works: the running Claude Code is found from CLAUDE_PID and answers
# --version (fake ps and binary, as tests/unit/claude-bin.test.sh does).
button_works() {
  local u b p
  u="$T_ROOT/uname.darwin"; printf '#!/bin/sh\necho Darwin\n' >"$u"; chmod +x "$u"; export AIONAS_UNAME=$u
  b="$HOME/Applications/Claude Code/claude"
  mkdir -p "$(dirname "$b")"; printf '#!/bin/sh\necho "2.1.330 (Claude Code)"\n' >"$b"; chmod +x "$b"
  p=$(mktemp "$T_ROOT/ps.XXXXXX"); printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$b" >"$p"; chmod +x "$p"
  export AIONAS_PS=$p CLAUDE_PID=4242
}

computer() {
  local src='{"source": "github", "repo": "Aionas-AI/aionas-claude-plugins", "ref": "aionas-savings-v0.8.2"}'
  t_enroll
  mkdir -p "$HOME/.claude"
  cat >"$(S)" <<EOF
{
  "theme": "dark",
  "extraKnownMarketplaces": {
    "aionas": {
      "source": $src,
      "autoUpdate": true
    },
    "other": {"source": {"source": "github", "repo": "x/y"}, "autoUpdate": true}
  },
  "enabledPlugins": {"aionas-savings@aionas": true}
}
EOF
}
block() { aionas_json_flatten "$(S)" | grep -v '^extraKnownMarketplaces\.aionas\.autoUpdate	'; }

test_flips_only_autoupdate_when_switch_on_and_button_works() {
  computer; sync "$(pol true w34)"; button_works
  local before; before=$(block)
  lib; t_rc 0 aionas_autoupdate_flip_run
  t_eq false "$(get extraKnownMarketplaces.aionas.autoUpdate)"
  t_eq "$before" "$(block)" "anything but the one scalar changed"
  t_contains "$(cat "$(S)")" '"source": {"source": "github", "repo": "Aionas-AI/aionas-claude-plugins", "ref": "aionas-savings-v0.8.2"},' "source/ref not byte for byte"
  t_eq true "$(get extraKnownMarketplaces.other.autoUpdate)"
  t_eq ok "$(cat "$(aionas_savings_dir)/update/selfcheck")"
  t_eq on "$(H rollout.auto_update_off | cut -f1)"
  t_eq autoUpdate "$(H rollout.auto_update_off | cut -f5)"
  t_ok ls "$(aionas_savings_dir)"/backup/settings.json.* >/dev/null
  # nothing left to do the next time
  local after; after=$(fp)
  t_rc 0 aionas_autoupdate_flip_run
  t_eq "$after" "$(fp)"
}

test_a_failed_self_check_keeps_auto_update_on() {
  computer; sync "$(pol true w34)"
  unset CLAUDE_PID
  local before; before=$(fp)
  lib; t_rc 1 aionas_autoupdate_flip_run
  t_eq "$before" "$(fp)"
  t_eq failed "$(H rollout.auto_update_off | cut -f1)"
  t_eq update_button_unavailable "$(H rollout.auto_update_off | cut -f4)"
  t_contains "$(aionas_health_build)" '"auto_update_off":{"state":"failed","code":"update_button_unavailable"'
  # a binary that does not answer --version: the same
  button_works; printf '#!/bin/sh\nexit 3\n' >"$HOME/Applications/Claude Code/claude"
  t_rc 1 aionas_autoupdate_flip_run
  t_eq true "$(get extraKnownMarketplaces.aionas.autoUpdate)"
}

each_switch_value_off() {
  computer; button_works
  case "$1" in
    off) sync "$(pol false w34)" ;;
    missing) sync "$(pol absent w34)" ;;
    old) sync "$(pol absent none)" ;;
    failed) export AIONAS_NOW=$T0 FAKE_CURL_EXIT=7; aionas_policy_sync; unset FAKE_CURL_EXIT ;;
    stale) sync "$(pol true w34)"; export AIONAS_NOW=$((T0 + 49 * 3600)) ;;
  esac
  local before; before=$(fp)
  lib; t_rc 0 aionas_autoupdate_flip_run
  t_eq "$before" "$(fp)" "wrote with the switch $1"
  t_eq true "$(get extraKnownMarketplaces.aionas.autoUpdate)"
  t_eq off_by_rollout "$(H rollout.auto_update_off | cut -f1)"
  t_ok test ! -e "$(aionas_savings_dir)/update/selfcheck"
}
test_switch_off_writes_nothing() { each_switch_value_off off; }
test_switch_missing_field_writes_nothing() { each_switch_value_off missing; }
test_old_gateway_writes_nothing() { each_switch_value_off old; }
test_failed_fetch_writes_nothing() { each_switch_value_off failed; }
test_stale_policy_writes_nothing() { each_switch_value_off stale; }

test_no_marketplace_entry_writes_nothing() {
  t_enroll; mkdir -p "$HOME/.claude"; printf '{"theme": "dark"}\n' >"$(S)"
  sync "$(pol true w34)"; button_works
  local before; before=$(fp)
  lib; t_rc 0 aionas_autoupdate_flip_run
  t_eq "$before" "$(fp)"
  t_eq on "$(H rollout.auto_update_off | cut -f1)"
}

test_a_switch_turned_off_later_undoes_nothing() {
  computer; sync "$(pol true w34)"; button_works
  lib; aionas_autoupdate_flip_run
  export AIONAS_NOW=$((T0 + 3600)); sync "$(pol false w34)"
  local before; before=$(fp)
  aionas_autoupdate_flip_run
  t_eq "$before" "$(fp)"
  t_eq false "$(get extraKnownMarketplaces.aionas.autoUpdate)"
}

test_a_write_that_moves_anything_else_is_put_back() {
  computer; sync "$(pol true w34)"; button_works
  local orig; orig=$(cat "$(S)")
  lib
  # an editor that (wrongly) also moved the marketplace ref
  aionas_settings_edit() {
    _aionas_settings_backup "$1"
    sed -e 's/"autoUpdate": true/"autoUpdate": false/' -e 's/aionas-savings-v0.8.2/main/' "$1" >"$1.x" && mv "$1.x" "$1"
    return 0
  }
  t_rc 1 aionas_autoupdate_flip_run
  t_eq "$orig" "$(cat "$(S)")" "not put back"
  t_eq marketplace_changed "$(H rollout.auto_update_off | cut -f4)"
}

test_the_editor_refuses_source_and_ref_whatever_asks() {
  computer
  local orig; orig=$(cat "$(S)")
  t_rc 5 aionas_settings_edit "$(S)" set-str main extraKnownMarketplaces aionas source ref
  t_rc 5 aionas_settings_edit "$(S)" del-key "" extraKnownMarketplaces aionas source
  t_eq "$orig" "$(cat "$(S)")"
}

test_hook_flips_through_the_session_start() {
  computer; sync "$(pol true w34)"; button_works
  export CLAUDE_PLUGIN_ROOT="$T_PLUGIN"
  local out
  out=$(printf '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}' | bash "$T_PLUGIN/hooks/settings-fix.sh" 2>&1)
  t_eq "" "$out"
  t_eq false "$(get extraKnownMarketplaces.aionas.autoUpdate)"
}

t_main "$@"
