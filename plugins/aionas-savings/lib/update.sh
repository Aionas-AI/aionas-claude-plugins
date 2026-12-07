# aionas-savings: the band's update marker and the Update button (wave 34,
# lane P1a; AIO-1146), and the What's-new version facts (AIO-1150). Sourced
# after lib/aionas.sh by hooks/update-check.sh, commands/aionas-update.sh and
# commands/aionas-bypass-lib.sh (the band's facts). POSIX sh; also bash 3.2
# and Git Bash.
#
# The release check (once per UTC day, hooks/update-check.sh) runs the
# running Claude Code itself (the binary F's self-check found from CLAUDE_PID,
# lib/claude-bin.sh; never `claude` from PATH):
#     <binary> plugin marketplace update aionas
# which is a git fetch of the public marketplace repository, the same request
# auto-update makes. It runs in a clean environment (HOME, CLAUDE_CONFIG_DIR
# when set, a fixed system PATH; on Windows the system folders an exe needs):
# no alias, no session variable, nothing about the person. The plugin itself
# makes no network call and takes no URL from any answer. The marker then
# compares local files only:
#     running    .claude-plugin/plugin.json of this plugin
#     installed  <config>/plugins/installed_plugins.json, aionas-savings@aionas
#     latest     the local marketplace copy's .claude-plugin/marketplace.json
# The Update button (commands/aionas-update.sh) re-checks the binary, then runs
#     <binary> plugin marketplace update aionas
#     <binary> plugin update aionas-savings@aionas
# one at a time, both within one 120 s cap. Nothing here ever writes
# settings.json, nor the marketplace's source, ref or autoUpdate (W34-8; the
# autoUpdate flip is lane P3a's, behind its switch).
#
# Its own files, under savings/update/ (beside the self-check's):
#   release.day    the UTC day of the last release check (one a day at most)
#   release.code   ok | failed | timeout | no_binary  of the last check
#   button.last    "<epoch> <ok|failed> <version|-> <code>" of the last press
. "$AIONAS_LIB/changelog.sh"

AIONAS_UPDATE_PLUGIN=aionas-savings
AIONAS_UPDATE_MARKET=aionas
# The press and the daily check: at most this many tenths of a second.
AIONAS_UPDATE_TENTHS=${AIONAS_UPDATE_TENTHS:-1200}
# A failed press shows "update failed" for a day, then the plain marker again.
AIONAS_UPDATE_FAILED_FOR=86400

_aionas_up_ver_ok() {
  printf '%s\n' "$1" | LC_ALL=C grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-+][A-Za-z0-9.-]{1,24})?$'
}

# aionas_ver_lt A B: exit 0 when version A is older than B (major.minor.patch;
# a pre-release suffix is not compared).
aionas_ver_lt() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    split(a, x, /[.+-]/); split(b, y, /[.+-]/)
    for (i = 1; i <= 3; i++) { if (x[i] + 0 < y[i] + 0) exit 0; if (x[i] + 0 > y[i] + 0) exit 1 }
    exit 1
  }' </dev/null
}

aionas_update_dir() { echo "$(aionas_savings_dir)/update"; }

# aionas_update_cfg: Claude Code's config folder (CLAUDE_CONFIG_DIR, else ~/.claude).
aionas_update_cfg() {
  if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then echo "$CLAUDE_CONFIG_DIR"; else echo "$(aionas_home)/.claude"; fi
}

# aionas_update_market_dir: the local copy of the aionas marketplace, where
# Claude Code keeps it (known_marketplaces.json), else the default place.
aionas_update_market_dir() {
  _um_cfg=$(aionas_update_cfg)
  _um_loc=$(aionas_json_flatten "$_um_cfg/plugins/known_marketplaces.json" 2>/dev/null | aionas_json_get_str "$AIONAS_UPDATE_MARKET.installLocation" 2>/dev/null)
  _um_loc=$(_aionas_cb_winpath "$_um_loc")
  case "$_um_loc" in
    /*"
"* | '') ;;
    /*) echo "$_um_loc"; return 0 ;;
  esac
  echo "$_um_cfg/plugins/marketplaces/$AIONAS_UPDATE_MARKET"
}

# aionas_update_latest: the aionas-savings version the local marketplace copy
# publishes; nothing (exit 1) when there is none.
aionas_update_latest() {
  _ul=$(aionas_json_flatten "$(aionas_update_market_dir)/.claude-plugin/marketplace.json" 2>/dev/null | awk -F '\t' -v n="$AIONAS_UPDATE_PLUGIN" '
    $1 ~ /^plugins\.[0-9]+\.name$/ && $2 == "s" && $3 == n { split($1, p, "."); if (i == "") i = p[2] }
    $1 ~ /^plugins\.[0-9]+\.version$/ && $2 == "s" { split($1, p, "."); v[p[2]] = $3 }
    END { if (i != "" && (i in v)) print v[i] }')
  _aionas_up_ver_ok "$_ul" || return 1
  echo "$_ul"
}

# aionas_update_installed: the version Claude Code has installed (the user
# scope's entry, else the first); nothing (exit 1) when there is none.
aionas_update_installed() {
  _ui=$(aionas_json_flatten "$(aionas_update_cfg)/plugins/installed_plugins.json" 2>/dev/null | awk -F '\t' -v k="plugins.$AIONAS_UPDATE_PLUGIN@$AIONAS_UPDATE_MARKET" '
    index($1, k ".") == 1 {
      r = substr($1, length(k) + 2)
      if (r ~ /^[0-9]+\.scope$/ && $3 == "user") { split(r, p, "."); u = p[1] }
      if (r ~ /^[0-9]+\.version$/ && $2 == "s") { split(r, p, "."); v[p[1]] = $3; if (f == "") f = p[1] }
    }
    END { if (u != "" && (u in v)) print v[u]; else if (f != "") print v[f] }')
  _aionas_up_ver_ok "$_ui" || return 1
  echo "$_ui"
}

# aionas_update_prev_version: the newest older version of this plugin still in
# Claude Code's plugin cache beside the running one (.../aionas-savings/0.7.0
# next to .../0.8.0): this computer ran it before, so What's new is due. "-"
# for a first install, or a plugin not run from the cache (a checkout).
aionas_update_prev_version() {
  _pv_root=${AIONAS_PLUGIN_ROOT%/}
  _pv_run=$(aionas_plugin_version)
  if ! _aionas_up_ver_ok "$_pv_run" || [ "${_pv_root##*/}" != "$_pv_run" ]; then
    echo -
    return 0
  fi
  _pv_best=""
  for _pv_d in "$(dirname "$_pv_root")"/*; do
    _pv_n=${_pv_d##*/}
    [ -d "$_pv_d" ] && [ ! -L "$_pv_d" ] || continue
    _aionas_up_ver_ok "$_pv_n" || continue
    aionas_ver_lt "$_pv_n" "$_pv_run" || continue
    if [ -z "$_pv_best" ] || aionas_ver_lt "$_pv_best" "$_pv_n"; then _pv_best=$_pv_n; fi
  done
  echo "${_pv_best:--}"
}

# aionas_update_state: the band's fact line
#   update <latest|-> <none|available|installed|failed> <button 0|1>
# available  the marketplace has a newer version than the running one
# installed  Claude Code already installed it: a restart applies it
# failed     the last press for that version failed (less than a day ago)
# button     1 only when the self-check passed (the button can update)
aionas_update_state() {
  _us_run=$(aionas_plugin_version)
  _us_lat=$(aionas_update_latest) || _us_lat=-
  _us_btn=0
  [ "$(aionas_claude_selfcheck)" = ok ] && _us_btn=1
  _us_st=none
  if _aionas_up_ver_ok "$_us_run" && [ "$_us_lat" != - ] && aionas_ver_lt "$_us_run" "$_us_lat"; then
    _us_ins=$(aionas_update_installed) || _us_ins=""
    if [ -n "$_us_ins" ] && ! aionas_ver_lt "$_us_ins" "$_us_lat"; then
      _us_st=installed
    else
      _us_st=available
      _us_last=$(sed -n '1p' "$(aionas_update_dir)/button.last" 2>/dev/null)
      _us_now=$(aionas_now)
      if printf '%s\n' "$_us_last" | awk -F '\t' -v v="$_us_lat" -v now="$_us_now" -v span="$AIONAS_UPDATE_FAILED_FOR" '
        NF >= 3 && $1 ~ /^[0-9]+$/ && $2 == "failed" && $3 == v && $1 + span > now && $1 <= now + 300 { f = 1 }
        END { exit f ? 0 : 1 }'; then
        _us_st=failed
      fi
    fi
  fi
  printf 'update\t%s\t%s\t%s\n' "$_us_lat" "$_us_st" "$_us_btn"
}

# aionas_update_run BIN TENTHS ARG...: run the Claude Code binary with ARG in
# a clean environment, at most TENTHS tenths of a second, output dropped.
# Exit 0 on success, 124 on the time cap, 1 otherwise.
aionas_update_run() {
  _ur_bin=$1
  _ur_cap=$2
  shift 2
  if [ "$(aionas_os)" = windows ]; then
    /usr/bin/env -i HOME="$(aionas_home)" USERPROFILE="${USERPROFILE:-}" APPDATA="${APPDATA:-}" \
      LOCALAPPDATA="${LOCALAPPDATA:-}" SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" TEMP="${TEMP:-}" TMP="${TMP:-}" \
      PATH=/usr/bin:/mingw64/bin:/c/Windows/System32 ${CLAUDE_CONFIG_DIR:+CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"} \
      "$_ur_bin" "$@" </dev/null >/dev/null 2>&1 &
  else
    /usr/bin/env -i HOME="$(aionas_home)" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
      ${CLAUDE_CONFIG_DIR:+CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"} \
      "$_ur_bin" "$@" </dev/null >/dev/null 2>&1 &
  fi
  _ur_p=$!
  _ur_i=0
  while kill -0 "$_ur_p" 2>/dev/null; do
    if [ "$_ur_i" -ge "$_ur_cap" ]; then
      kill "$_ur_p" 2>/dev/null
      wait "$_ur_p" 2>/dev/null
      AIONAS_UPDATE_USED=$_ur_i
      return 124
    fi
    sleep 0.1
    _ur_i=$((_ur_i + 1))
  done
  wait "$_ur_p" 2>/dev/null
  _ur_rc=$?
  AIONAS_UPDATE_USED=$_ur_i
  [ "$_ur_rc" -eq 0 ] && return 0
  return 1
}

# aionas_update_check: the release check behind the marker, at most once per
# UTC day (the day is recorded before the request, so even a stopped check
# makes no second request that day). No binary (the self-check did not pass):
# no request, and the next session tries again. Prints nothing.
aionas_update_check() {
  _uc_d=$(aionas_update_dir)
  aionas_mkdir "$_uc_d" || return 1
  _uc_day=$(aionas_day_utc)
  [ "$(sed -n '1p' "$_uc_d/release.day" 2>/dev/null)" = "$_uc_day" ] && return 0
  aionas_lock_try update-check 300 || return 0
  if [ "$(aionas_claude_selfcheck)" != ok ] && [ -n "${CLAUDE_PID:-}" ]; then
    aionas_claude_bin_check >/dev/null 2>&1
  fi
  _uc_bin=$(sed -n '1p' "$_uc_d/binary" 2>/dev/null)
  if [ "$(aionas_claude_selfcheck)" != ok ] || ! _aionas_cb_validate "$_uc_bin" >/dev/null 2>&1; then
    printf 'no_binary\n' | aionas_write_atomic "$_uc_d/release.code"
    aionas_lock_release update-check
    return 0
  fi
  printf '%s\n' "$_uc_day" | aionas_write_atomic "$_uc_d/release.day"
  aionas_update_run "$_uc_bin" "$AIONAS_UPDATE_TENTHS" plugin marketplace update "$AIONAS_UPDATE_MARKET"
  case $? in
    0) _uc_code=ok ;;
    124) _uc_code=timeout ;;
    *) _uc_code=failed ;;
  esac
  printf '%s\n' "$_uc_code" | aionas_write_atomic "$_uc_d/release.code"
  aionas_lock_release update-check
  return 0
}

# _aionas_up_pid_alive PID: the process is still running (Windows: the
# fixed-path PowerShell, since Git Bash's kill does not know Windows pids).
_aionas_up_pid_alive() {
  case "$1" in '' | *[!0-9]*) return 1 ;; esac
  if [ "$(aionas_os)" = windows ]; then
    "${AIONAS_POWERSHELL:-/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}" -NoProfile -NonInteractive \
      -Command "if (Get-Process -Id $1 -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }" >/dev/null 2>&1
    return $?
  fi
  kill -0 "$1" 2>/dev/null
}

# _aionas_up_done RESULT VERSION CODE: record the press.
_aionas_up_done() {
  printf '%s\t%s\t%s\t%s\n' "$(aionas_now)" "$1" "${2:--}" "$3" | aionas_write_atomic "$(aionas_update_dir)/button.last"
}

# aionas_update_now: the Update button. Re-validates the binary the self-check
# found (absolute, named claude, executable, the same pid still running it),
# then the two Claude Code commands, one at a time, within one cap. Prints one
# line for the person; exit 0 when the newer version is installed.
aionas_update_now() {
  _un_d=$(aionas_update_dir)
  aionas_mkdir "$_un_d" || { echo "The update did not start. This version keeps working."; return 1; }
  _un_lat=$(aionas_update_latest) || _un_lat=-
  _un_fail="The update did not finish. This version keeps working, and you can try again."
  _un_bin=$(sed -n '1p' "$_un_d/binary" 2>/dev/null)
  _un_pid=$(sed -n '1p' "$_un_d/pid" 2>/dev/null)
  _un_code=""
  if [ "$(aionas_claude_selfcheck)" != ok ]; then
    _un_code=no_selfcheck
  elif ! _aionas_cb_validate "$_un_bin" >/dev/null 2>&1; then
    _un_code=bad_binary
  elif ! _aionas_up_pid_alive "$_un_pid"; then
    _un_code=not_running
  elif [ "$(CLAUDE_PID=$_un_pid aionas_claude_bin 2>/dev/null)" != "$_un_bin" ]; then
    _un_code=changed
  fi
  if [ -n "$_un_code" ]; then
    _aionas_up_done failed "$_un_lat" "$_un_code"
    echo "$_un_fail"
    return 1
  fi
  aionas_lock_try update-now 300 || { echo "An update is already running."; return 1; }
  _un_left=$AIONAS_UPDATE_TENTHS
  aionas_update_run "$_un_bin" "$_un_left" plugin marketplace update "$AIONAS_UPDATE_MARKET"
  _un_rc=$?
  _un_left=$((_un_left - ${AIONAS_UPDATE_USED:-0}))
  if [ $_un_rc -eq 0 ]; then
    _un_lat=$(aionas_update_latest) || _un_lat=-
    [ "$_un_left" -gt 0 ] || _un_rc=124
  fi
  if [ $_un_rc -eq 0 ]; then
    aionas_update_run "$_un_bin" "$_un_left" plugin update "$AIONAS_UPDATE_PLUGIN@$AIONAS_UPDATE_MARKET"
    _un_rc=$?
  fi
  aionas_lock_release update-now
  _un_ins=$(aionas_update_installed) || _un_ins=""
  if [ $_un_rc -eq 0 ] && [ -n "$_un_ins" ] && { [ "$_un_lat" = - ] || ! aionas_ver_lt "$_un_ins" "$_un_lat"; }; then
    _aionas_up_done ok "$_un_ins" ok
    echo "Aionas savings $_un_ins is installed. Restart Claude to use it."
    return 0
  fi
  case $_un_rc in 124) _un_code=timeout ;; 0) _un_code=not_installed ;; *) _un_code=failed ;; esac
  _aionas_up_done failed "$_un_lat" "$_un_code"
  echo "$_un_fail"
  return 1
}

# aionas_update_notes running|latest: the release notes the band shows, as
# "version <v>" then lib/changelog.sh's item / he lines: the running
# version's (What's new, from this plugin's CHANGELOG.md) or the newer one's
# (the update marker, from the local marketplace copy). Nothing when unknown.
aionas_update_notes() {
  case "${1:-}" in
    running)
      _un_v=$(aionas_plugin_version)
      _un_f="$AIONAS_PLUGIN_ROOT/CHANGELOG.md"
      ;;
    latest)
      _un_v=$(aionas_update_latest) || return 0
      _un_f="$(aionas_update_market_dir)/plugins/$AIONAS_UPDATE_PLUGIN/CHANGELOG.md"
      ;;
    *) return 2 ;;
  esac
  _aionas_up_ver_ok "$_un_v" || return 0
  printf 'version\t%s\n' "$_un_v"
  aionas_changelog_section "$_un_f" "$_un_v"
  return 0
}
