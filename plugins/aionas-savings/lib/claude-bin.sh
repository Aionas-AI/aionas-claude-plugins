# aionas-savings: find the Claude Code binary that runs this session, and
# check that it works (wave 34, foundation F; AIO-1146 point 2). The update
# button (P1a) and the autoUpdate flip (P3a) depend on it: W34-2, a computer
# never ends with auto-update off and a button that cannot update.
#
# The binary is the running Claude Code itself, found from CLAUDE_PID (the
# app gives every command hook its own pid), NEVER `claude` from PATH: inside
# Claude Desktop there is often no standalone CLI, and a PATH lookup could run
# whatever a project or package put first on PATH.
#   macOS   /bin/ps -o comm= -p <pid>   (the full executable path)
#   Linux   readlink /proc/<pid>/exe
#   Windows the fixed-path PowerShell, (Get-Process -Id <pid>).Path (Git Bash's
#           ps does not know Windows pids), C:\x\y -> /c/x/y
# The result must be an absolute path to an executable file named claude or
# claude.exe (or the native installer's .../claude/versions/<x.y.z>); a
# symlink must point at such a file directly (a link to a link is refused).
#
# Files under savings/update/ (written by aionas_claude_bin_check only):
#   selfcheck       ok | unavailable:<code>   (the button shows only on ok)
#   binary          the absolute path (present only while selfcheck is ok)
#   pid             the CLAUDE_PID it was found from
#   claude_version  the version --version printed (x.y.z)
#   checked_at      epoch of the check
# Codes: no_pid unsupported_os not_found bad_path not_claude not_executable
# version_failed timeout.
#
# Test seams (like AIONAS_UNAME): AIONAS_PS, AIONAS_PROC, AIONAS_POWERSHELL,
# AIONAS_CLAUDE_CHECK_TENTHS (the --version time cap, 50 = 5 s).

_aionas_cb_ok_name() {
  case "${1##*/}" in claude | claude.exe) return 0 ;; esac
  printf '%s\n' "$1" | LC_ALL=C grep -Eq '/claude/versions/[0-9]+\.[0-9]+\.[0-9]+$'
}

# _aionas_cb_validate PATH: print PATH and exit 0 when it is usable, else
# print the code and exit 1.
_aionas_cb_validate() {
  case "$1" in
    '' | *"
"*) echo not_found; return 1 ;;
    /*) ;;
    *) echo bad_path; return 1 ;;
  esac
  _aionas_cb_ok_name "$1" || { echo not_claude; return 1; }
  if [ -L "$1" ]; then
    _cb_t=$(readlink "$1" 2>/dev/null) || { echo not_found; return 1; }
    case "$_cb_t" in /*) ;; *) _cb_t="$(dirname "$1")/$_cb_t" ;; esac
    [ ! -L "$_cb_t" ] || { echo not_claude; return 1; }
    _aionas_cb_ok_name "$_cb_t" || { echo not_claude; return 1; }
  fi
  [ -e "$1" ] || { echo not_found; return 1; }
  [ -f "$1" ] && [ -x "$1" ] || { echo not_executable; return 1; }
  printf '%s\n' "$1"
}

# _aionas_cb_winpath PATH: C:\x\y -> /c/x/y (Git Bash); anything else as is.
_aionas_cb_winpath() {
  case "$1" in
    [A-Za-z]:\\*)
      _cw_d=$(printf '%s' "${1%%:*}" | tr 'A-Z' 'a-z')
      printf '/%s%s\n' "$_cw_d" "$(printf '%s' "${1#?:}" | tr '\\' '/')"
      ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# aionas_claude_bin: print the binary's absolute path (exit 0), or the code
# of why there is none (exit 1).
aionas_claude_bin() {
  _cb_pid=${CLAUDE_PID:-}
  case "$_cb_pid" in '' | *[!0-9]*) echo no_pid; return 1 ;; esac
  [ ${#_cb_pid} -le 10 ] || { echo no_pid; return 1; }
  case "$(aionas_os)" in
    darwin)
      _cb_p=$(${AIONAS_PS:-/bin/ps} -o comm= -p "$_cb_pid" 2>/dev/null | sed -n '1s/[[:space:]]*$//p')
      ;;
    linux)
      _cb_p=$(readlink "${AIONAS_PROC:-/proc}/$_cb_pid/exe" 2>/dev/null)
      ;;
    windows)
      _cb_p=$("${AIONAS_POWERSHELL:-/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}" -NoProfile -NonInteractive \
        -Command "(Get-Process -Id $_cb_pid).Path" 2>/dev/null | tr -d '\r' | sed -n '1p')
      _cb_p=$(_aionas_cb_winpath "$_cb_p")
      ;;
    *) echo unsupported_os; return 1 ;;
  esac
  _aionas_cb_validate "$_cb_p"
}

# aionas_claude_bin_check: find the binary and run `<binary> --version` in a
# clean environment (HOME only; on Windows also the system folders an exe
# needs), at most 5 s. Writes the savings/update/ files above. Exit 0 when the
# self-check passed. Prints nothing.
aionas_claude_bin_check() {
  _ck_d="$(aionas_savings_dir)/update"
  aionas_mkdir "$_ck_d" || return 1
  _ck_bin=$(aionas_claude_bin)
  _ck_rc=$?
  _ck_code=""
  _ck_ver=""
  if [ $_ck_rc -ne 0 ]; then
    _ck_code=$_ck_bin
  else
    _ck_out=$(mktemp "$_ck_d/.version.XXXXXX" 2>/dev/null) || return 1
    if [ "$(aionas_os)" = windows ]; then
      /usr/bin/env -i HOME="$(aionas_home)" USERPROFILE="${USERPROFILE:-}" APPDATA="${APPDATA:-}" \
        LOCALAPPDATA="${LOCALAPPDATA:-}" SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" TEMP="${TEMP:-}" TMP="${TMP:-}" \
        "$_ck_bin" --version </dev/null >"$_ck_out" 2>/dev/null &
    else
      /usr/bin/env -i HOME="$(aionas_home)" "$_ck_bin" --version </dev/null >"$_ck_out" 2>/dev/null &
    fi
    _ck_p=$!
    _ck_i=0
    _ck_late=""
    while kill -0 "$_ck_p" 2>/dev/null; do
      if [ $_ck_i -ge "${AIONAS_CLAUDE_CHECK_TENTHS:-50}" ]; then
        kill "$_ck_p" 2>/dev/null
        _ck_late=1
        break
      fi
      sleep 0.1
      _ck_i=$((_ck_i + 1))
    done
    wait "$_ck_p" 2>/dev/null
    _ck_vrc=$?
    _ck_ver=$(sed -n '1p' "$_ck_out" 2>/dev/null | LC_ALL=C grep -Eo '^[0-9]+\.[0-9]+\.[0-9]+' | sed -n '1p')
    rm -f "$_ck_out"
    if [ -n "$_ck_late" ]; then
      _ck_code=timeout
    elif [ $_ck_vrc -ne 0 ] || [ -z "$_ck_ver" ]; then
      _ck_code=version_failed
    fi
  fi
  aionas_now | aionas_write_atomic "$_ck_d/checked_at"
  if [ -n "$_ck_code" ]; then
    rm -f "$_ck_d/binary" "$_ck_d/pid" "$_ck_d/claude_version"
    printf 'unavailable:%s\n' "$_ck_code" | aionas_write_atomic "$_ck_d/selfcheck"
    return 1
  fi
  printf '%s\n' "$_ck_bin" | aionas_write_atomic "$_ck_d/binary"
  printf '%s\n' "$CLAUDE_PID" | aionas_write_atomic "$_ck_d/pid"
  printf '%s\n' "$_ck_ver" | aionas_write_atomic "$_ck_d/claude_version"
  printf 'ok\n' | aionas_write_atomic "$_ck_d/selfcheck"
  return 0
}

# aionas_claude_selfcheck: print the last self-check (ok | unavailable:<code>),
# "unavailable:not_checked" when none ran yet.
aionas_claude_selfcheck() {
  _cs_v=$(sed -n '1p' "$(aionas_savings_dir)/update/selfcheck" 2>/dev/null)
  case "$_cs_v" in
    ok) echo ok ;;
    unavailable:*)
      case "${_cs_v#unavailable:}" in
        '' | *[!a-z0-9_]*) echo unavailable:unknown ;;
        *) echo "$_cs_v" ;;
      esac
      ;;
    *) echo unavailable:not_checked ;;
  esac
}
