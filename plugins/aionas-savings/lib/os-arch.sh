# aionas-savings: this computer's operating system and CPU, in the words the
# gateway uses for the scanner binaries (wave 34, AIO-1138). Sourced by
# hooks/script-refresh.sh and hooks/first-scan.sh. POSIX sh; bash 3.2 and Git
# Bash. uname is looked up at fixed system paths only, never on PATH:
# AIONAS_UNAME replaces it in tests (as in lib/platform.sh).

# _aionas_uname_bin: the uname to run, or exit 1 when there is none.
_aionas_uname_bin() {
  if [ -n "${AIONAS_UNAME:-}" ]; then
    [ -x "$AIONAS_UNAME" ] || return 1
    echo "$AIONAS_UNAME"; return 0
  fi
  for _ua_b in /usr/bin/uname /bin/uname; do
    [ -x "$_ua_b" ] && { echo "$_ua_b"; return 0; }
  done
  return 1
}

# aionas_arch: arm64 | amd64 | other (nothing printed and exit 1 when unknown).
aionas_arch() {
  _ar_u=$(_aionas_uname_bin) || return 1
  case "$("$_ar_u" -m 2>/dev/null)" in
    arm64 | aarch64 | ARM64) echo arm64 ;;
    x86_64 | amd64 | AMD64) echo amd64 ;;
    *) return 1 ;;
  esac
}

# aionas_os_fixed: darwin | linux | windows from the same fixed uname.
aionas_os_fixed() {
  _of_u=$(_aionas_uname_bin) || return 1
  case "$("$_of_u" -s 2>/dev/null)" in
    Darwin) echo darwin ;;
    Linux) echo linux ;;
    MINGW* | MSYS* | CYGWIN* | Windows_NT) echo windows ;;
    *) return 1 ;;
  esac
}

# aionas_os_arch: "<os>-<arch>" (darwin-arm64, darwin-amd64, linux-arm64,
# linux-amd64, windows-amd64, windows-arm64), exit 1 and nothing printed when
# either part is unknown.
aionas_os_arch() {
  _oa_o=$(aionas_os_fixed) || return 1
  _oa_a=$(aionas_arch) || return 1
  printf '%s-%s\n' "$_oa_o" "$_oa_a"
}

# aionas_scan_asset_name: the manifest name of the scanner build for this
# computer (aionas-scan-darwin-arm64, ..., aionas-scan-windows-amd64.exe).
aionas_scan_asset_name() {
  _sn_oa=$(aionas_os_arch) || return 1
  case "$_sn_oa" in
    windows-*) printf 'aionas-scan-%s.exe\n' "$_sn_oa" ;;
    *) printf 'aionas-scan-%s\n' "$_sn_oa" ;;
  esac
}

# aionas_scan_installed_name: the file the scanner has on this computer
# (aionas-scan, aionas-scan.exe on Windows).
aionas_scan_installed_name() {
  case "$(aionas_os_fixed 2>/dev/null)" in windows) echo aionas-scan.exe ;; *) echo aionas-scan ;; esac
}

# aionas_scan_find: the installed history scanner, looked up the fixed way
# (AIONAS_SCAN_BIN, then tools/ and bin/ of the agent folder), never PATH: a
# project or package could put its own aionas-scan there and have it run
# detached (AIO-1072). Exit 1 and nothing printed when there is none.
aionas_scan_find() {
  if [ -n "${AIONAS_SCAN_BIN:-}" ]; then
    [ -x "$AIONAS_SCAN_BIN" ] && { echo "$AIONAS_SCAN_BIN"; return 0; }
    return 1
  fi
  for _sf_b in "$(aionas_agent_dir)/tools/aionas-scan" "$(aionas_agent_dir)/tools/aionas-scan.exe" \
    "$(aionas_agent_dir)/bin/aionas-scan" "$(aionas_agent_dir)/bin/aionas-scan.exe"; do
    [ -f "$_sf_b" ] && [ ! -L "$_sf_b" ] && [ -x "$_sf_b" ] && { echo "$_sf_b"; return 0; }
  done
  return 1
}

# aionas_scan_completed: exit 0 when the scanner's state file shows a run that
# finished (it writes last_run_day when a run ends, capped or not). The file is
# the scanner's (~/.aionas/agent/state/scan/state.json); only that one key is
# looked for, nothing else is read out of it.
aionas_scan_completed() {
  _sc_f="$(aionas_agent_dir)/state/scan/state.json"
  [ -f "$_sc_f" ] && [ ! -L "$_sc_f" ] || return 1
  LC_ALL=C grep -aEq '"last_run_day"[[:space:]]*:[[:space:]]*"[0-9]{4}-[0-9]{2}-[0-9]{2}"' "$_sc_f" 2>/dev/null
}
