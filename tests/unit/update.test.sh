#!/usr/bin/env bash
# lib/update.sh, hooks/update-check.sh and commands/aionas-update.sh: the
# band's update marker and the Update button (wave 34, lane P1a; AIO-1146).
# A fake Claude Code binary stands in for the running one (found by F's
# self-check) and a fake marketplace copy for the public one: N = 0.8.2
# installed and running, N+1 = 0.8.4 (tests/fixtures/marketplace-N1).
. "$(dirname "$0")/../lib/harness.sh"
N1="$T_REPO/tests/fixtures/marketplace-N1"
HOOK="$T_PLUGIN/hooks/update-check.sh"
CMD="$T_PLUGIN/commands/aionas-update.sh"
T0=1796385600 # 2026-12-04T12:00:00Z
TAB=$(printf '\t')

U() { echo "$(aionas_savings_dir)/update"; }
MKT() { echo "$HOME/.claude/plugins/marketplaces/aionas"; }
installed() { aionas_update_installed; }
calls() { cat "$FAKE_DIR/calls" 2>/dev/null; }

# setup: N installed and running from Claude Code's plugin cache, the local
# marketplace copy at N, the self-check passed for a fake binary run by this
# test's own (live) pid.
setup() {
  . "$T_PLUGIN/lib/update.sh"
  t_enroll
  export AIONAS_NOW=$T0
  mkdir -p "$(MKT)/.claude-plugin" "$(MKT)/plugins/aionas-savings"
  printf '{"name":"aionas","plugins":[{"name":"aionas-savings","source":"./plugins/aionas-savings","version":"0.8.2"}]}\n' >"$(MKT)/.claude-plugin/marketplace.json"
  printf '{"version":2,"plugins":{"aionas-savings@aionas":[{"scope":"user","version":"0.8.2"}]}}\n' >"$HOME/.claude/plugins/installed_plugins.json"
  ROOT="$HOME/.claude/plugins/cache/aionas/aionas-savings/0.8.2"
  mkdir -p "$ROOT/.claude-plugin"
  printf '{"name":"aionas-savings","version":"0.8.2"}\n' >"$ROOT/.claude-plugin/plugin.json"
  sed "s/^## 0\.8\.0 /## 0.8.2 /" "$T_REPO/tests/fixtures/changelog-w34.md" >"$ROOT/CHANGELOG.md"
  export AIONAS_PLUGIN_ROOT="$ROOT"
  # The fake binary: records its arguments and environment next to itself;
  # "marketplace update" copies N+1 in when $FAKE_DIR/publish exists, "plugin
  # update" installs the marketplace's version; $FAKE_DIR/mode = unreachable |
  # update_fails | hang.
  FAKE_DIR=$(mktemp -d "$T_ROOT/bin.XXXXXX")
  BIN="$FAKE_DIR/claude"
  cat >"$BIN" <<EOF
#!/bin/bash
d="$FAKE_DIR"
printf '%s\n' "\$*" >>"\$d/calls"
env >"\$d/env.last"
mode=\$(cat "\$d/mode" 2>/dev/null)
mkt="\$HOME/.claude/plugins/marketplaces/aionas"
case "\$1 \$2 \$3" in
  "plugin marketplace update")
    [ "\$mode" = hang ] && sleep 20
    [ "\$mode" = unreachable ] && exit 1
    if [ -f "\$d/publish" ]; then cp "$N1/.claude-plugin/marketplace.json" "\$mkt/.claude-plugin/marketplace.json"; cp "$N1/plugins/aionas-savings/CHANGELOG.md" "\$mkt/plugins/aionas-savings/CHANGELOG.md"; fi
    exit 0 ;;
  "plugin update aionas-savings@aionas")
    [ "\$mode" = update_fails ] && exit 1
    v=\$(sed -n 's/.*"aionas-savings", "source": "[^"]*", "version": "\([^"]*\)".*/\1/p' "\$mkt/.claude-plugin/marketplace.json" | head -1)
    [ -n "\$v" ] || exit 0
    printf '{"version":2,"plugins":{"aionas-savings@aionas":[{"scope":"user","version":"%s"}]}}\n' "\$v" >"\$HOME/.claude/plugins/installed_plugins.json"
    exit 0 ;;
esac
exit 0
EOF
  chmod +x "$BIN"
  mkdir -p "$(U)"
  printf 'ok\n' >"$(U)/selfcheck"
  printf '%s\n' "$BIN" >"$(U)/binary"
  printf '%s\n' "$$" >"$(U)/pid"
  # The same binary still runs under that pid (macOS ps seam).
  local f; f="$T_ROOT/uname.darwin"; printf '#!/bin/sh\necho Darwin\n' >"$f"; chmod +x "$f"; export AIONAS_UNAME="$f"
  PS=$(mktemp "$T_ROOT/ps.XXXXXX"); printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$BIN" >"$PS"; chmod +x "$PS"; export AIONAS_PS="$PS"
  unset CLAUDE_PID
}
publish() { : >"$FAKE_DIR/publish"; }

test_n_only_published_shows_no_marker() {
  setup
  aionas_update_check
  t_eq "plugin marketplace update aionas" "$(calls)"
  t_eq "$(printf 'update\t0.8.2\tnone\t1')" "$(aionas_update_state)"
}

test_n_plus_1_published_shows_the_marker_with_its_version_within_one_session_start() {
  setup
  publish
  bash "$HOOK" </dev/null
  t_eq "$(printf 'update\t0.8.4\tavailable\t1')" "$(aionas_update_state)"
  t_eq 0.8.2 "$(installed)" "nothing updates on its own"
  t_eq ok "$(cat "$(U)/release.code")"
}

test_the_release_check_runs_once_per_utc_day() {
  setup
  publish
  bash "$HOOK" </dev/null
  bash "$HOOK" </dev/null
  bash "$HOOK" </dev/null
  t_eq 1 "$(calls | wc -l | tr -d ' ')"
  export AIONAS_NOW=$((T0 + 86400))
  bash "$HOOK" </dev/null
  t_eq 2 "$(calls | wc -l | tr -d ' ')"
}

test_the_request_carries_nothing_about_the_person() {
  setup
  export AIONAS_SESSION_ID=s1 ANTHROPIC_API_KEY=sk-test ANTHROPIC_BASE_URL=https://gw.example.test AIONAS_SECRET=x
  aionas_update_check
  local env; env=$(cat "$FAKE_DIR/env.last")
  t_eq "HOME PATH" "$(printf '%s\n' "$env" | sed 's/=.*//' | grep -Ev '^(_|PWD|SHLVL|OLDPWD)$' | sort | tr '\n' ' ' | sed 's/ $//')"
  t_contains "$env" "HOME=$HOME"
  t_contains "$env" "PATH=/usr/bin:/bin:/usr/sbin:/sbin"
  t_lacks "$env" "$T_ALIAS"
  t_lacks "$env" sk-test
  t_lacks "$env" gw.example.test
  t_eq "plugin marketplace update aionas" "$(calls)"
  # CLAUDE_CONFIG_DIR is passed when set (the same config the session uses).
  rm -f "$(U)/release.day"
  export CLAUDE_CONFIG_DIR="$HOME/.claude"
  aionas_update_check
  t_contains "$(cat "$FAKE_DIR/env.last")" "CLAUDE_CONFIG_DIR=$HOME/.claude"
}

test_unreachable_marketplace_keeps_n_and_no_marker() {
  setup
  printf 'unreachable\n' >"$FAKE_DIR/mode"
  aionas_update_check
  t_eq failed "$(cat "$(U)/release.code")"
  t_eq "$(printf 'update\t0.8.2\tnone\t1')" "$(aionas_update_state)"
  t_eq 0.8.2 "$(installed)"
}

test_no_binary_means_no_request_and_a_retry_next_session() {
  setup
  printf 'unavailable:not_found\n' >"$(U)/selfcheck"
  aionas_update_check
  t_eq "" "$(calls)"
  t_eq no_binary "$(cat "$(U)/release.code")"
  t_ok test ! -e "$(U)/release.day"
  t_eq "$(printf 'update\t0.8.2\tnone\t0')" "$(aionas_update_state)" "no button"
}

test_three_session_starts_without_a_press_leave_n_installed() {
  setup
  publish
  local i
  for i in 0 1 2; do
    export AIONAS_NOW=$((T0 + i * 86400))
    bash "$HOOK" </dev/null
  done
  t_eq 0.8.2 "$(installed)"
  t_lacks "$(calls)" "plugin update"
  t_eq "$(printf 'update\t0.8.4\tavailable\t1')" "$(aionas_update_state)"
}

test_the_button_updates_one_command_at_a_time_and_says_a_restart_applies_it() {
  setup
  publish
  aionas_update_check
  : >"$FAKE_DIR/calls"
  local out; out=$(bash "$CMD")
  t_eq 0 $?
  t_eq "Aionas savings 0.8.4 is installed. Restart Claude to use it." "$out"
  t_eq "$(printf 'plugin marketplace update aionas\nplugin update aionas-savings@aionas')" "$(calls)"
  t_eq 0.8.4 "$(installed)"
  t_eq "$(printf 'update\t0.8.4\tinstalled\t1')" "$(aionas_update_state)"
  t_contains "$(cat "$(U)/button.last")" "${TAB}ok${TAB}0.8.4${TAB}ok"
}

test_a_failed_update_keeps_n_says_so_and_the_button_comes_back() {
  setup
  publish
  aionas_update_check
  printf 'unreachable\n' >"$FAKE_DIR/mode"
  local out; out=$(bash "$CMD")
  t_eq 1 $?
  t_eq "The update did not finish. This version keeps working, and you can try again." "$out"
  t_eq 0.8.2 "$(installed)"
  t_eq "$(printf 'update\t0.8.4\tfailed\t1')" "$(aionas_update_state)"
  printf 'update_fails\n' >"$FAKE_DIR/mode"
  t_rc 1 bash "$CMD" >/dev/null
  t_eq 0.8.2 "$(installed)"
  # A day later the plain marker again.
  export AIONAS_NOW=$((T0 + 86400 + 1))
  t_eq "$(printf 'update\t0.8.4\tavailable\t1')" "$(aionas_update_state)"
}

test_the_button_stops_at_its_time_cap() {
  setup
  publish
  printf 'hang\n' >"$FAKE_DIR/mode"
  export AIONAS_UPDATE_TENTHS=5
  local t1; t1=$(date +%s)
  t_rc 1 aionas_update_now >/dev/null
  [ $(($(date +%s) - t1)) -lt 10 ] || t_fail "the cap did not stop the update"
  t_contains "$(cat "$(U)/button.last")" "${TAB}timeout"
}

test_the_button_revalidates_the_binary_and_never_runs_another() {
  setup
  publish
  # Self-check not passed: the button refuses, runs nothing.
  printf 'unavailable:version_failed\n' >"$(U)/selfcheck"
  t_rc 1 aionas_update_now >/dev/null
  t_eq "" "$(calls)"
  t_contains "$(cat "$(U)/button.last")" no_selfcheck
  printf 'ok\n' >"$(U)/selfcheck"
  # A relative path, or a file not named claude.
  printf 'claude\n' >"$(U)/binary"
  t_rc 1 aionas_update_now >/dev/null
  cp "$BIN" "$FAKE_DIR/other"; printf '%s\n' "$FAKE_DIR/other" >"$(U)/binary"
  t_rc 1 aionas_update_now >/dev/null
  t_eq "" "$(calls)"
  # The pid no longer runs: not_running.
  printf '%s\n' "$BIN" >"$(U)/binary"
  printf '999999\n' >"$(U)/pid"
  t_rc 1 aionas_update_now >/dev/null
  t_contains "$(cat "$(U)/button.last")" not_running
  # The pid now runs another Claude Code: changed.
  printf '%s\n' "$$" >"$(U)/pid"
  printf '#!/bin/sh\necho /usr/local/bin/claude\n' >"$PS"
  t_rc 1 aionas_update_now >/dev/null
  t_contains "$(cat "$(U)/button.last")" changed
  t_eq "" "$(calls)"
}

test_neither_the_check_nor_the_button_writes_settings_or_the_marketplace_source() {
  setup
  publish
  printf '{"extraKnownMarketplaces":{"aionas":{"source":{"source":"github","repo":"Aionas-AI/aionas-claude-plugins","ref":"test"},"autoUpdate":true}}}\n' >"$HOME/.claude/settings.json"
  local before; before=$(cat "$HOME/.claude/settings.json")
  aionas_update_check
  bash "$CMD" >/dev/null
  t_eq "$before" "$(cat "$HOME/.claude/settings.json")"
  t_lacks "$(grep -v '^[[:space:]]*#' "$T_PLUGIN/lib/update.sh" "$CMD" "$HOOK")" settings.json
  t_lacks "$(grep -v '^[[:space:]]*#' "$T_PLUGIN/lib/update.sh" "$CMD" "$HOOK")" autoUpdate
}

test_the_marketplace_copy_is_found_where_claude_code_keeps_it() {
  setup
  local alt="$HOME/elsewhere/aionas"
  mkdir -p "$alt/.claude-plugin"
  cp "$N1/.claude-plugin/marketplace.json" "$alt/.claude-plugin/marketplace.json"
  printf '{"aionas":{"source":{"source":"github","repo":"x/y"},"installLocation":"%s","autoUpdate":true}}\n' "$alt" >"$HOME/.claude/plugins/known_marketplaces.json"
  t_eq "$alt" "$(aionas_update_market_dir)"
  t_eq 0.8.4 "$(aionas_update_latest)"
  printf '{"aionas":{"installLocation":"relative/path"}}\n' >"$HOME/.claude/plugins/known_marketplaces.json"
  t_eq "$(MKT)" "$(aionas_update_market_dir)"
}

test_installed_prefers_the_user_scope_and_bad_versions_are_none() {
  setup
  printf '{"plugins":{"aionas-savings@aionas":[{"scope":"project","version":"0.6.0"},{"scope":"user","version":"0.7.0"}]}}\n' >"$HOME/.claude/plugins/installed_plugins.json"
  t_eq 0.7.0 "$(installed)"
  printf '{"plugins":{"aionas-savings@aionas":[{"scope":"user","version":"0.8.2; rm"}]}}\n' >"$HOME/.claude/plugins/installed_plugins.json"
  t_rc 1 aionas_update_installed
  printf '{"plugins":[{"name":"aionas-savings","version":"../x"}]}\n' >"$(MKT)/.claude-plugin/marketplace.json"
  t_rc 1 aionas_update_latest
  t_eq "$(printf 'update\t-\tnone\t1')" "$(aionas_update_state)"
}

test_versions_compare_by_number() {
  . "$T_PLUGIN/lib/update.sh"
  t_ok aionas_ver_lt 0.7.0 0.8.2
  t_ok aionas_ver_lt 0.8.9 0.8.30
  t_ok aionas_ver_lt 0.9.9 1.0.0
  t_not aionas_ver_lt 0.8.2 0.8.2
  t_not aionas_ver_lt 0.10.0 0.9.0
}

test_previous_version_from_the_plugin_cache_or_none() {
  setup
  t_eq - "$(aionas_update_prev_version)" "a first install"
  local c="$HOME/.claude/plugins/cache/aionas/aionas-savings"
  mkdir -p "$c/0.6.1" "$c/0.7.0" "$c/0.9.0" "$c/junk" "$c/0.7.0.bak"
  ln -s "$c/0.6.1" "$c/0.7.9"
  t_eq 0.7.0 "$(aionas_update_prev_version)"
  AIONAS_PLUGIN_ROOT="$T_PLUGIN" t_eq - "$(AIONAS_PLUGIN_ROOT="$T_PLUGIN" aionas_update_prev_version)" "a checkout"
}

test_notes_of_the_running_and_the_newer_version() {
  setup
  t_eq "$(printf 'version\t0.8.2\nitem\tA calmer band with a side panel\nitem\tUpdates wait for you\nitem\tA plain bullet without a bold lead\nhe\tפס רגוע עם פאנל צדדי')" "$(bash "$CMD" --notes running)"
  t_eq "$(printf 'version\t0.8.2')" "$(bash "$CMD" --notes latest)" "no notes in the copy: the version only"
  publish
  aionas_update_check
  t_eq "$(printf 'version\t0.8.4\nitem\tThe saved figure reads 1.9B, not 1894.4M\nitem\tUpdates wait for you')" "$(bash "$CMD" --notes latest)"
  t_rc 2 bash "$CMD" --bogus
}

test_the_hook_does_nothing_unenrolled_or_under_cursor() {
  setup
  publish
  t_unenroll
  bash "$HOOK" </dev/null
  t_eq "" "$(calls)"
  t_enroll
  printf '{"hook_event_name":"sessionStart","cursor_version":"1.7.0","conversation_id":"c1"}' | bash "$HOOK"
  t_eq "" "$(calls)"
  t_eq "" "$(bash "$HOOK" </dev/null)" "prints nothing"
}

t_main "$@"
