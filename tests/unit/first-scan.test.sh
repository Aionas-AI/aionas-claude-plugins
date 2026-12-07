#!/usr/bin/env bash
# AIO-1140 (wave 34): hooks/first-scan.sh. The one install can leave the first
# history scan to the plugin (savings/scan-deferred); the first Claude Code
# session then starts ONE full scan, and later sessions run today's daily
# incremental. Every check is on the fake scanner's recorded arguments and on
# the files in the temporary HOME, never on internal variables.
. "$(dirname "$0")/../lib/harness.sh"
H="$T_PLUGIN/hooks"
FIX="$T_REPO/tests/fixtures/cursor"
T0=1792490400 # 2026-10-20T10:00:00Z
CC_START='{"session_id":"cc-1","hook_event_name":"SessionStart","source":"startup","cwd":"/tmp"}'

agent() { echo "$HOME/.aionas/agent"; }
sdir() { aionas_savings_dir; }
state_file() { echo "$(agent)/state/scan/state.json"; }
marker() { echo "$(sdir)/scan-deferred"; }
first() { printf '%s' "${PAYLOAD:-$CC_START}" | bash "$H/first-scan.sh"; }
daily() { printf '%s' "$CC_START" | bash "$H/daily-scan.sh"; }

# fake_scanner [finish]: a scanner that records its arguments; with "finish" it
# also writes a state file the way the real one does when a run ends.
fake_scanner() {
  local bin; bin=$(mktemp -d "$T_ROOT/scan.XXXXXX")/aionas-scan
  {
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/scan.log"\n' "$HOME"
    [ "${1:-}" = finish ] && printf 'mkdir -p "%s" && printf %s > "%s"\n' "$(dirname "$(state_file)")" "'{\"version\":1,\"last_run_day\":\"2026-10-20\",\"files\":{}}'" "$(state_file)"
  } >"$bin"
  chmod 755 "$bin"; export AIONAS_SCAN_BIN=$bin
}
# scans: the recorded runs, one line each (waits up to 3 s for a detached one).
scans() {
  local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do [ -s "$HOME/scan.log" ] && break; sleep 0.2; done
  cat "$HOME/scan.log" 2>/dev/null
}
quiet() { sleep 0.6; }
defer() { mkdir -p "$(sdir)"; printf '2026-10-20T09:00:00Z installer=1.2.3\n' >"$(marker)"; }
done_state() { mkdir -p "$(dirname "$(state_file)")"; printf '{"version":1,"last_run_day":"2026-10-19","files":{}}\n' >"$(state_file)"; }
prepare() { t_enroll; export AIONAS_NOW=$T0; unset AIONAS_SCAN_BIN CURSOR_VERSION CLAUDECODE; }

test_aio1140_a_deferred_install_gets_one_full_scan_at_the_first_session() {
  prepare; fake_scanner; defer
  out=$(first); t_rc 0 first; t_eq "" "$out" "the hook prints nothing"
  t_eq "--mode full --source plugin --max-seconds 120 --post" "$(scans)" "exact scanner arguments"
  t_ok test -f "$(marker)"
  t_eq 0 "$(t_calls)" "the hook itself makes no request (the scanner uploads)"
}

test_aio1140_a_second_session_does_not_start_another_while_the_first_may_still_run() {
  prepare; fake_scanner; defer
  first; scans >/dev/null
  AIONAS_NOW=$((T0 + 60)); export AIONAS_NOW
  first; quiet
  t_eq 1 "$(wc -l <"$HOME/scan.log" | tr -d ' ')" "one run only"
}

test_aio1140_when_the_scan_finished_the_marker_goes_and_no_second_full_scan_runs() {
  prepare; fake_scanner finish; defer
  first; scans >/dev/null; quiet
  t_ok test -f "$(state_file)"
  AIONAS_NOW=$((T0 + 3600)); export AIONAS_NOW
  first; quiet
  t_not test -e "$(marker)"
  t_eq 1 "$(wc -l <"$HOME/scan.log" | tr -d ' ')" "still one full scan"
  first; quiet
  t_eq 1 "$(wc -l <"$HOME/scan.log" | tr -d ' ')"
}

test_aio1140_an_installer_scan_means_no_second_full_scan() {
  prepare; fake_scanner; done_state
  first; quiet
  t_eq "" "$(cat "$HOME/scan.log" 2>/dev/null)" "state, no marker: nothing"
}

test_aio1140_a_stale_marker_next_to_a_finished_state_is_removed_without_a_scan() {
  prepare; fake_scanner; done_state; defer
  first; quiet
  t_not test -e "$(marker)"
  t_eq "" "$(cat "$HOME/scan.log" 2>/dev/null)"
}

test_aio1140_a_state_file_without_a_finished_run_does_not_count() {
  prepare; fake_scanner; defer
  mkdir -p "$(dirname "$(state_file)")"; printf '{"version":1,"files":{}}\n' >"$(state_file)"
  first
  t_eq "--mode full --source plugin --max-seconds 120 --post" "$(scans)"
}

test_aio1140_without_a_marker_nothing_runs() {
  prepare; fake_scanner
  first; quiet
  t_eq "" "$(cat "$HOME/scan.log" 2>/dev/null)"
}

test_aio1140_a_marker_that_is_a_symlink_is_ignored() {
  prepare; fake_scanner
  mkdir -p "$(sdir)"; printf 'x\n' >"$HOME/elsewhere"; ln -s "$HOME/elsewhere" "$(marker)"
  first; quiet
  t_eq "" "$(cat "$HOME/scan.log" 2>/dev/null)"
}

test_aio1140_a_missing_scanner_is_reported_missing_and_the_marker_stays() {
  prepare; defer
  out=$(first); t_rc 0 first; t_eq "" "$out"
  t_eq missing "$(cut -f1 "$(sdir)/health/component.scanner")"
  t_eq not_installed "$(cut -f4 "$(sdir)/health/component.scanner")"
  t_ok test -f "$(marker)"
}

test_aio1140_the_scanner_in_the_agent_tools_folder_is_found() {
  prepare; defer
  mkdir -p "$(agent)/tools"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/scan.log"\n' "$HOME" >"$(agent)/tools/aionas-scan"; chmod 755 "$(agent)/tools/aionas-scan"
  first
  t_eq "--mode full --source plugin --max-seconds 120 --post" "$(scans)"
}

test_aio1140_a_scanner_planted_on_path_is_never_used() {
  prepare; defer
  local bin; bin=$(mktemp -d "$T_ROOT/path.XXXXXX")
  printf '#!/bin/sh\necho planted >"%s/planted"\n' "$HOME" >"$bin/aionas-scan"; chmod 755 "$bin/aionas-scan"
  PATH="$bin:$PATH" first; quiet
  t_not test -e "$HOME/planted"
}

test_aio1140_not_enrolled_and_cursor_do_nothing() {
  prepare; fake_scanner; defer
  t_unenroll; first; quiet
  t_eq "" "$(cat "$HOME/scan.log" 2>/dev/null)" "not enrolled"
  t_enroll
  PAYLOAD=$(sed 's|"transcript_path": null|"transcript_path": null|' "$FIX/session-start.json") first; quiet
  t_eq "" "$(cat "$HOME/scan.log" 2>/dev/null)" "Cursor"
}

test_aio1140_a_scan_that_never_finishes_is_tried_three_times_then_dropped() {
  prepare; fake_scanner; defer
  local i
  for i in 1 2 3; do
    AIONAS_NOW=$((T0 + i * 1000)); export AIONAS_NOW
    first; sleep 0.4
  done
  t_eq 3 "$(wc -l <"$HOME/scan.log" | tr -d ' ')" "three tries, 15 minutes apart"
  AIONAS_NOW=$((T0 + 5000)); export AIONAS_NOW
  first; quiet
  t_eq 3 "$(wc -l <"$HOME/scan.log" | tr -d ' ')" "no fourth"
  t_not test -e "$(marker)"
}

test_aio1140_the_daily_incremental_waits_for_the_first_full_scan() {
  prepare; fake_scanner; defer
  daily; quiet
  t_eq "" "$(cat "$HOME/scan.log" 2>/dev/null)" "marker, no finished scan: daily does nothing"
  t_not test -f "$(sdir)/scan.day"
  done_state
  daily
  t_eq "--incremental" "$(scans)" "after a finished scan the daily run is today's"
}

test_aio1140_without_a_marker_the_daily_scan_is_unchanged() {
  prepare; fake_scanner
  daily
  t_eq "--incremental" "$(scans)"
}

test_aio1140_the_hook_names_its_upload_for_the_egress_manifest() {
  t_ok grep -q "^AIONAS_FIRST_SCAN_EGRESS='aionas-scan --mode full --source plugin --post -> POST /enroll/v1/savings/retro" "$H/first-scan.sh"
  t_not grep -Eq '(^|[^A-Za-z_])(curl|aionas_http)' <(grep -vE '^[[:space:]]*#' "$H/first-scan.sh")
}

t_main "$@"
