#!/usr/bin/env bash
# aionas-savings hook: first-scan (SessionStart, async). AIO-1140 (wave 34).
# When the one install had the plugin do the first scan (it wrote
# ~/.aionas/agent/savings/scan-deferred instead of scanning), the first Claude
# Code session starts ONE full history scan here:
#   aionas-scan --mode full --source plugin --max-seconds 120 --post
# detached at low priority, like hooks/daily-scan.sh (same nice/trap shape; the
# scanner is looked up the same fixed way, never PATH). Later sessions run
# today's daily --incremental.
#
# It runs only when the marker exists AND the scanner's own state
# (~/.aionas/agent/state/scan/state.json) shows no finished run. A computer
# whose installer already scanned has that state and no marker: nothing runs;
# a stale marker next to a finished state is removed. The marker is removed
# when the scan is seen to have finished, not when it was started (a scan that
# died before saving is tried again, at most 3 times, 15 minutes apart).
# Observe-only: not behind any rollout switch (W34-3). A computer without the
# scanner records health/component.scanner = missing and does nothing else.
# Claude Code only. Prints nothing, exits 0.
#
# The upload is the scanner's, not this hook's: the line below is what it
# sends; tests/security/egress-manifest.sh lists it as "delegated".
AIONAS_FIRST_SCAN_EGRESS='aionas-scan --mode full --source plugin --post -> POST /enroll/v1/savings/retro with the enrollment alias: run{source,mode,status,sessions,scanner_version}, totals[]{day,repo,project_path,kind,key,count,sessions,input_tokens,output_tokens,cache_read_tokens,cache_write_5m_tokens,cache_write_1h_tokens,tokens,cost_usd}'
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/os-arch.sh" 2>/dev/null || exit 0
aionas_claude_code_only
cat >/dev/null 2>&1 || true

aionas_enroll_has_alias || exit 0
aionas_enroll_gateway >/dev/null 2>&1 || exit 0
dir=$(aionas_savings_dir)
marker="$dir/scan-deferred"
[ -f "$marker" ] && [ ! -L "$marker" ] || exit 0
aionas_mkdir "$dir" || exit 0
# The installer (or an earlier run of this hook) already got a scan to finish.
if aionas_scan_completed; then
  rm -f "$marker" "$dir/first-scan.started" "$dir/first-scan.attempts"
  exit 0
fi
bin=$(aionas_scan_find) || bin=""
if [ -z "$bin" ]; then
  aionas_health_set component.scanner missing - 0 not_installed >/dev/null 2>&1 || true
  exit 0
fi
aionas_lock_try first-scan 300 || exit 0
now=$(aionas_now)
last=$(cat "$dir/first-scan.started" 2>/dev/null)
aionas_is_uint "${last:-x}" || last=0
tries=$(cat "$dir/first-scan.attempts" 2>/dev/null)
aionas_is_uint "${tries:-x}" || tries=0
if [ "$tries" -ge 3 ]; then
  # Three tries and still no finished run: the daily incremental takes over.
  rm -f "$marker" "$dir/first-scan.started" "$dir/first-scan.attempts"
elif [ $((now - last)) -ge 900 ] || [ "$last" -eq 0 ]; then
  printf '%s\n' "$now" | aionas_write_atomic "$dir/first-scan.started"
  printf '%s\n' $((tries + 1)) | aionas_write_atomic "$dir/first-scan.attempts"
  # Detached: stdio closed, immune to the session's hangup; this hook returns now.
  if [ -x /usr/bin/nice ]; then
    (cd "$dir" && trap '' HUP && exec /usr/bin/nice -n 19 "$bin" --mode full --source plugin --max-seconds 120 --post </dev/null >/dev/null 2>&1) &
  else
    (cd "$dir" && trap '' HUP && exec "$bin" --mode full --source plugin --max-seconds 120 --post </dev/null >/dev/null 2>&1) &
  fi
fi
aionas_lock_release first-scan
exit 0
