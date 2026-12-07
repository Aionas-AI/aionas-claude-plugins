# aionas-savings: the usage probe (AIO-892, W25P-P3 and P3b). Sourced by
# hooks/usage-probe.sh only (not by aionas.sh). POSIX sh; also bash 3.2 and Git
# Bash. A member who runs Claude Code in Claude Desktop or the VS Code
# extension never renders the status line, so the status-line tap sends no
# weekly figure. This runs Claude Code's own /usage command, once every 4 hours, and
# sends its whole text to the organization's own gateway, which reads the
# figure out of it. The plugin does not parse the text for the gateway; the one
# thing it keeps is the Fable weekly figure, locally, for the limit guard
# (lib/limit-guard.sh, W33-10), which sends nothing of it.
#
# Privacy (the owner's ruling): the full text of the result goes to the
# organization's gateway, including Claude Code's own "what's contributing"
# section: local folder names, skill, sub-agent and MCP names, request counts.
# Prompts and replies never do. Claude Code fetches the figures with its own
# login; Aionas never reads a token.
# Nothing is run from PATH (AIO-1072, finding 3): claude comes from its known
# install places only (aionas_up_find_bin), never from inside the workspace,
# and starts through /usr/bin/env -i with a short list of variables
# (aionas_up_launch): no timeout and no perl, which a project could shadow.

# The probe runs at most this often per computer (stamp), and is skipped when
# the status-line tap stored a weekly figure this recently.
AIONAS_UP_INTERVAL=14400
# Output of the child larger than this is not read (the child is stopped).
AIONAS_UP_MAX_BYTES=65536
# A result text (decoded, in bytes) larger than this is not sent.
AIONAS_UP_MAX_RESULT=32768
# Seconds the child gets (the test seam AIONAS_USAGE_PROBE_TIMEOUT may only lower it).
AIONAS_UP_TIMEOUT=20
# UNVERIFIED (no Claude extension is installed on the machine this was built
# on): the extension roots under the home folder, and where the extension keeps
# its bundled binary relative to the folder anthropic.claude-code-<version>[-<platform>].
# A wrong guess finds nothing, which is safe: no binary means nothing happens.
AIONAS_UP_VSCODE_ROOTS=".vscode/extensions .vscode-insiders/extensions"
AIONAS_UP_VSCODE_REL="resources/native-binary"

_up_pid=""
_up_out=""
_up_body=""
_up_resp=""
_up_lockheld=""

# aionas_up_tap_fresh NOW: exit 0 when the status-line tap stored a figure less
# than 4 hours ago (state/plan-usage/claude.last is "pct|reset|at").
aionas_up_tap_fresh() {
  _uf_f="$(aionas_agent_dir)/state/plan-usage/claude.last"
  [ -f "$_uf_f" ] || return 1
  _uf_p="" _uf_r="" _uf_at=""
  IFS='|' read -r _uf_p _uf_r _uf_at <"$_uf_f"
  aionas_is_uint "${_uf_at:-x}" || return 1
  _uf_d=$(($1 - _uf_at))
  [ "$_uf_d" -ge 0 ] && [ "$_uf_d" -lt "$AIONAS_UP_INTERVAL" ]
}

# aionas_up_mod_fresh NOW: exit 0 when the mod (hooks/usage.tsx, wave 34,
# AIO-1134) posted or confirmed a rate-limit figure less than 4 hours ago
# (savings/usage/mod.last, lines "epoch kind pct reset seen"). The probe is the
# fallback for a computer whose mod posts nothing; it never runs next to a mod
# that does, so nothing is counted twice.
aionas_up_mod_fresh() {
  _um_t=$(awk -F '\t' '{ for (i = 1; i <= 5; i += 4) if ($i ~ /^[0-9]+$/ && $i + 0 > m) m = $i + 0 } END { print m + 0 }' \
    "$(aionas_savings_dir)/usage/mod.last" 2>/dev/null)
  aionas_is_uint "${_um_t:-x}" && [ "$_um_t" -gt 0 ] || return 1
  _um_d=$(($1 - _um_t))
  [ "$_um_d" -ge 0 ] && [ "$_um_d" -lt "$AIONAS_UP_INTERVAL" ]
}

# aionas_up_health CODE [ok]: record the probe's result in health/usage_probe
# (a token, never text). The last-ok time moves only with "ok".
aionas_up_health() {
  _uh_at=$(awk -F '\t' 'NR == 1 { print $3; exit }' "$(aionas_savings_dir)/health/usage_probe" 2>/dev/null)
  aionas_is_uint "${_uh_at:-x}" || _uh_at=0
  [ "${2:-}" = ok ] && _uh_at=$(aionas_now)
  aionas_health_set usage_probe "$1" - "$_uh_at" "$1" >/dev/null 2>&1
  return 0
}

# aionas_up_stamp_fresh NOW: exit 0 when a probe started less than 4 hours ago.
aionas_up_stamp_fresh() {
  _us_t=$(cat "$(aionas_savings_dir)/usage-probe.last" 2>/dev/null)
  aionas_is_uint "${_us_t:-x}" || return 1
  _us_d=$(($1 - _us_t))
  [ "$_us_d" -ge 0 ] && [ "$_us_d" -lt "$AIONAS_UP_INTERVAL" ]
}

# aionas_up_exec_file PATH: an absolute path to an executable regular file.
aionas_up_exec_file() {
  case "$1" in /*) ;; *) return 1 ;; esac
  [ -f "$1" ] && [ -x "$1" ]
}

# aionas_up_newest_first: names on stdin (each holding a X.Y.Z version), newest
# version first by number (2.1.100 before 2.1.99), never by text or mtime.
aionas_up_newest_first() {
  awk 'match($0, /[0-9]+\.[0-9]+\.[0-9]+/) { split(substr($0, RSTART, RLENGTH), a, "."); printf "%s\t%s\t%s\t%s\n", a[1], a[2], a[3], $0 }' |
    sort -t "$(printf '\t')" -k1,1nr -k2,2nr -k3,3nr -k4,4 | cut -f4
}

# aionas_up_desktop_list: the runnable Claude Desktop bundles, newest version
# first, one per line: "V<TAB>path" when the build folder holds a .verified
# file (Desktop's own mark), else "U<TAB>path". Anything with a symlink on the
# way is left out: the version folder, the build folder (or <X.Y.Z> itself for
# the second layout), claude.app, Contents, MacOS and the binary. A symlink
# there could point the 4-hourly run at a program the member never installed.
aionas_up_desktop_list() {
  _dl_base="$(aionas_home)/Library/Application Support/Claude/claude-code"
  for _dl_v in $(ls -1 "$_dl_base" 2>/dev/null | grep -E '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$' | aionas_up_newest_first); do
    [ ! -L "$_dl_base/$_dl_v" ] && [ -d "$_dl_base/$_dl_v" ] || continue
    for _dl_h in "$_dl_base/$_dl_v"/*; do
      [ ! -L "$_dl_h" ] && [ -d "$_dl_h" ] || continue
      _dl_c="$_dl_h/claude.app/Contents/MacOS/claude"
      if [ ! -L "$_dl_h/claude.app" ] && [ ! -L "$_dl_h/claude.app/Contents" ] && [ ! -L "$_dl_h/claude.app/Contents/MacOS" ] &&
        [ ! -L "$_dl_c" ] && aionas_up_exec_file "$_dl_c"; then
        if [ -f "$_dl_h/.verified" ] && [ ! -L "$_dl_h/.verified" ]; then printf 'V\t%s\n' "$_dl_c"; else printf 'U\t%s\n' "$_dl_c"; fi
      fi
    done
    _dl_c="$_dl_base/$_dl_v/claude"
    if [ ! -L "$_dl_c" ] && aionas_up_exec_file "$_dl_c"; then
      if [ -f "$_dl_base/$_dl_v/.verified" ] && [ ! -L "$_dl_base/$_dl_v/.verified" ]; then printf 'V\t%s\n' "$_dl_c"; else printf 'U\t%s\n' "$_dl_c"; fi
    fi
  done
}

# aionas_up_phys DIR: DIR with every symlink resolved; exit 1 when it is not a
# folder that can be entered.
aionas_up_phys() { (cd "$1" 2>/dev/null && pwd -P); }

# aionas_up_in_workspace PATH: exit 0 (refuse) when PATH, or the target of a
# PATH that is a symlink, lies inside the session's workspace: the current
# folder or CLAUDE_PROJECT_DIR. A workspace that is the home folder itself is
# not one here (every known place is under it). A path that cannot be
# resolved counts as inside.
aionas_up_in_workspace() {
  # Every folder on the whole symlink chain (at most 40 hops; more, or a
  # cycle, counts as inside) must lie outside the workspace.
  _iw_dirs=$(aionas_up_phys "$(dirname "$1")") || return 0
  _iw_p=$1 _iw_n=0
  while [ -L "$_iw_p" ]; do
    _iw_n=$((_iw_n + 1)); [ "$_iw_n" -le 40 ] || return 0
    _iw_l=$(readlink "$_iw_p" 2>/dev/null) || return 0
    case "$_iw_l" in /*) ;; *) _iw_l="$(dirname "$_iw_p")/$_iw_l" ;; esac
    _iw_t=$(aionas_up_phys "$(dirname "$_iw_l")") || return 0
    _iw_p="$_iw_t/$(basename "$_iw_l")"
    _iw_dirs="$_iw_dirs
$_iw_t"
  done
  _iw_h=$(aionas_up_phys "$(aionas_home)") || return 0
  for _iw_w in "$PWD" "${CLAUDE_PROJECT_DIR:-}"; do
    [ -n "$_iw_w" ] || continue
    _iw_w=$(aionas_up_phys "$_iw_w") || continue
    [ "$_iw_w" = "$_iw_h" ] && continue
    [ "$_iw_w" = / ] && return 0
    _iw_ifs=$IFS; IFS='
'
    for _iw_x in $_iw_dirs; do
      case "$_iw_x/" in "$_iw_w"/*) IFS=$_iw_ifs; return 0 ;; esac
    done
    IFS=$_iw_ifs
  done
  return 1
}

# aionas_up_find_bin: print the claude binary to run, else exit 1. Never PATH
# (a project or package can put its own claude there), and never a candidate
# inside the workspace (aionas_up_in_workspace).
#   1. the native installer's ~/.local/bin/claude (claude.exe on Windows), the
#      old local install ~/.claude/local/claude, then /opt/homebrew/bin,
#      /usr/local/bin and /usr/bin (an absolute, executable, regular file)
#   2. macOS, Claude Desktop's bundled Claude Code, the newest version that has
#      one: ~/Library/Application Support/Claude/claude-code/<X.Y.Z>/<12 hex>/claude.app/Contents/MacOS/claude
#      (VERIFIED on a Mac with 2.1.304 and 2.1.308). The layout the issue text
#      names, <X.Y.Z>/claude, is tried second (UNVERIFIED, never seen). When
#      any build has a .verified file (Desktop's own mark, in the build folder)
#      the newest verified one wins over a newer unverified one. A path with a
#      symlink on the way is never used (see aionas_up_desktop_list).
#   3. the VS Code extension's bundled binary, newest version (UNVERIFIED path).
# Windows Desktop: no path is cited anywhere, so only PATH is tried there.
aionas_up_find_bin() {
  _fb=$(aionas_up_find_any) || return 1
  aionas_up_in_workspace "$_fb" && return 1
  printf '%s\n' "$_fb"
}

aionas_up_find_any() {
  _fb_h=$(aionas_home)
  for _fb in "$_fb_h/.local/bin/claude" "$_fb_h/.local/bin/claude.exe" "$_fb_h/.claude/local/claude" \
    /opt/homebrew/bin/claude /usr/local/bin/claude /usr/bin/claude; do
    if aionas_up_exec_file "$_fb"; then printf '%s\n' "$_fb"; return 0; fi
  done
  if [ "$(aionas_os)" = darwin ]; then
    _fb_list=$(aionas_up_desktop_list)
    _fb=$(printf '%s\n' "$_fb_list" | awk -F '\t' '$1 == "V" { print $2; exit }')
    [ -n "$_fb" ] || _fb=$(printf '%s\n' "$_fb_list" | awk -F '\t' '$1 == "U" { print $2; exit }')
    if [ -n "$_fb" ]; then printf '%s\n' "$_fb"; return 0; fi
  fi
  for _fb_r in $AIONAS_UP_VSCODE_ROOTS; do
    _fb_dir="$(aionas_home)/$_fb_r"
    for _fb_e in $(ls -1 "$_fb_dir" 2>/dev/null | grep -E '^anthropic\.claude-code-[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}(-[A-Za-z0-9._]+)*$' | aionas_up_newest_first); do
      for _fb_n in claude claude.exe; do
        _fb_c="$_fb_dir/$_fb_e/$AIONAS_UP_VSCODE_REL/$_fb_n"
        if aionas_up_exec_file "$_fb_c"; then printf '%s\n' "$_fb_c"; return 0; fi
      done
    done
  done
  return 1
}

# aionas_up_iso EPOCH: RFC 3339 UTC, to the second.
aionas_up_iso() {
  date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null
}

# aionas_up_bin_version PATH: the Claude Code version the folder names on the
# way to the binary, when it does: Claude Desktop's
# .../claude-code/<X.Y.Z>/..., or the VS Code extension's
# anthropic.claude-code-<X.Y.Z>[-<platform>]/... . Nothing is run to find out;
# a native or system install has no such folder, and no version is printed for it.
aionas_up_bin_version() {
  printf '%s\n' "$1" | awk '
    function num(t,   n) {
      if (!match(t, /^[0-9]+\.[0-9]+\.[0-9]+/)) return ""
      n = substr(t, 1, RLENGTH)
      if (RLENGTH > 20) return ""
      return n
    }
    {
      if ((i = index($0, "/claude-code/")) > 0) v = num(substr($0, i + 13))
      else if ((i = index($0, "/anthropic.claude-code-")) > 0) v = num(substr($0, i + 23))
      else v = ""
      if (v != "") print v
    }'
}

# aionas_up_count NAME: count one result nobody sent. A local number under
# savings/counters, NOT the queue: the gateway's counter list does not know
# these names and rejects the whole batch (and the flush then drops every
# pending row), so it never goes through aionas_counter_inc.
aionas_up_count() { aionas_local_count "$1"; }
aionas_up_too_large() { aionas_up_count usage_probe_too_large; aionas_up_health too_large; }
aionas_up_bad_text() { aionas_up_count usage_probe_bad_text; aionas_up_health bad_text; }

# aionas_up_utf8_ok: stdin is one line of bytes; success only if it is valid
# UTF-8 (shortest forms, no surrogates, nothing above U+10FFFF). tr maps every
# byte to a one-letter class, then one anchored pattern checks the sequence.
aionas_up_utf8_ok() {
  LC_ALL=C tr '\000-\177' a 2>/dev/null |
    LC_ALL=C tr '\200-\217' p | LC_ALL=C tr '\220-\237' q | LC_ALL=C tr '\240-\277' r |
    LC_ALL=C tr '\302-\337' 2 | LC_ALL=C tr '\340' A | LC_ALL=C tr '\341-\354\356\357' 3 |
    LC_ALL=C tr '\355' D | LC_ALL=C tr '\360' F | LC_ALL=C tr '\361-\363' 4 | LC_ALL=C tr '\364' G |
    LC_ALL=C awk '{ ok = ($0 ~ /^(a|2[pqr]|3[pqr][pqr]|Ar[pqr]|D[pq][pqr]|F[qr][pqr][pqr]|4[pqr][pqr][pqr]|Gp[pqr][pqr])*$/) } END { exit !ok }'
}

# aionas_up_escapes_ok: stdin is the raw JSON string text; success only if every
# backslash starts one of the JSON escapes (\" \\ \/ \b \f \n \r \t, or \u and
# exactly four hex digits). Valid escapes are removed left to right, so an
# escaped backslash followed by a letter is read correctly; any backslash left
# over is a bad escape.
aionas_up_escapes_ok() {
  awk '{
    gsub(/\\(["\\\/bfnrt]|u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])/, "")
    if (index($0, "\\") > 0) bad = 1
  } END { exit bad }'
}

# aionas_up_stop_group: stop the child and everything it started. The child
# runs in its own process group (set -m, see aionas_up_run), so TERM goes to the
# whole group, then KILL after a 1 s grace. The plain-pid kill is the fallback
# for a shell that cannot make groups (Git Bash).
aionas_up_stop_group() {
  [ -n "$_up_pid" ] || return 0
  kill -TERM -- "-$_up_pid" 2>/dev/null
  kill -TERM "$_up_pid" 2>/dev/null
  sleep 1
  if kill -0 -- "-$_up_pid" 2>/dev/null || kill -0 "$_up_pid" 2>/dev/null; then
    kill -KILL -- "-$_up_pid" 2>/dev/null
    kill -KILL "$_up_pid" 2>/dev/null
  fi
  wait "$_up_pid" 2>/dev/null
  _up_pid=""
  return 0
}

# aionas_up_cleanup: stop the child group (TERM, 1 s, KILL), remove this run's
# files by name, release the lock. Safe to call twice.
aionas_up_cleanup() {
  aionas_up_stop_group
  if [ -n "$_up_out" ]; then rm -f "$_up_out"; _up_out=""; fi
  if [ -n "$_up_body" ]; then rm -f "$_up_body"; _up_body=""; fi
  if [ -n "$_up_resp" ]; then rm -f "$_up_resp"; _up_resp=""; fi
  if [ -n "$_up_lockheld" ]; then aionas_lock_release usage-probe; _up_lockheld=""; fi
  return 0
}

# aionas_up_launch BIN: exec BIN -p /usage ... (in the caller's subshell)
# through /usr/bin/env -i: a fixed PATH, AIONAS_USAGE_PROBE=1, and only the
# variables Claude Code needs to find its login, its temp folder and the
# network (proxies, CA files; on Windows the system folders). Nothing else of
# the hook's environment (NODE_OPTIONS, DYLD_*, tokens) reaches the child.
# No /usr/bin/env: exit 1, nothing runs.
aionas_up_launch() {
  [ -x /usr/bin/env ] || exit 1
  _ul_bin=$1
  set -- AIONAS_USAGE_PROBE=1 PATH=/usr/bin:/bin:/usr/sbin:/sbin
  for _ul_n in HOME USER LOGNAME LANG LC_ALL LC_CTYPE TZ TMPDIR CLAUDE_CONFIG_DIR \
    HTTPS_PROXY https_proxy HTTP_PROXY http_proxy NO_PROXY no_proxy NODE_EXTRA_CA_CERTS SSL_CERT_FILE SSL_CERT_DIR \
    USERPROFILE APPDATA LOCALAPPDATA SYSTEMROOT SystemRoot WINDIR COMSPEC TEMP TMP HOMEDRIVE HOMEPATH; do
    eval "_ul_v=\${$_ul_n-}"
    [ -n "$_ul_v" ] && set -- "$@" "$_ul_n=$_ul_v"
  done
  exec /usr/bin/env -i "$@" "$_ul_bin" -p "/usage" --no-session-persistence --output-format json
}

# aionas_up_run: the whole hook. Always returns 0 and prints nothing.
aionas_up_run() {
  aionas_enroll_has_alias || return 0
  aionas_enroll_gateway >/dev/null 2>&1 || return 0
  _r_dir=$(aionas_savings_dir)
  aionas_mkdir "$_r_dir" || return 0
  _r_now=$(aionas_now)
  aionas_up_stamp_fresh "$_r_now" && return 0
  aionas_up_tap_fresh "$_r_now" && return 0
  if aionas_up_mod_fresh "$_r_now"; then aionas_up_health skipped_mod_fresh; return 0; fi

  # The Claude login file: an API key or no subscription has no plan figure
  # (and /usage would print the cost view), so nothing is started for it. A
  # login file with no oauthAccount.accountUuid (or no login file) is an API-key
  # or gateway-routed member: no child is started.
  _r_acct="" _r_org="" _r_orgname=""
  _r_cj="${CLAUDE_CONFIG_DIR:-$(aionas_home)}/.claude.json"
  [ -f "$_r_cj" ] || return 0
  if [ -f "$_r_cj" ]; then
    _r_flat=$(aionas_json_flatten "$_r_cj" 2>/dev/null) || _r_flat=""
    _r_fields=$(printf '%s\n' "$_r_flat" | awk -F '\t' '
      $1 == "oauthAccount.billingType" { bt = $3 }
      $1 == "oauthAccount.accountUuid" { u = $3 }
      $1 == "oauthAccount.organizationUuid" && $2 == "s" { ou = $3 }
      END { printf "%s\037%s\037%s\n", bt, u, ou }')
    IFS="$(printf '\037')" read -r _r_bt _r_acct _r_org <<EOF
$_r_fields
EOF
    case "$_r_bt" in api | none) return 0 ;; esac
    [ -n "$_r_acct" ] || return 0
    . "$AIONAS_LIB/claude-account.sh" 2>/dev/null || return 0
    _r_acct=$(_pr_uuid "$_r_acct")
    _r_org=$(_pr_uuid "$_r_org")
    _r_orgname=$(printf '%s\n' "$_r_flat" | awk -F '\t' '$1 == "oauthAccount.organizationName" && $2 == "s" { print $3; exit }' | _pr_clean_name)
  fi

  _r_bin=$(aionas_up_find_bin) || { aionas_up_health no_binary; return 0; }

  aionas_lock_try usage-probe 120 || return 0
  _up_lockheld=1
  trap 'aionas_up_cleanup' EXIT
  trap 'aionas_up_cleanup; exit 0' HUP INT TERM
  # Another start may have won the race between the first check and the lock.
  aionas_up_stamp_fresh "$_r_now" && return 0
  aionas_up_tap_fresh "$_r_now" && return 0
  aionas_up_mod_fresh "$_r_now" && return 0

  # The fixed private working folder (the child leaves one empty memory/ dir
  # under the projects folder of its cwd, so it always runs from the same place).
  _r_pdir="$(aionas_agent_dir)/state/usage-probe"
  [ ! -L "$_r_pdir" ] || return 0
  aionas_mkdir "$_r_pdir" || return 0
  [ -d "$_r_pdir" ] && [ ! -L "$_r_pdir" ] || return 0
  chmod 700 "$_r_pdir" 2>/dev/null
  # Leftovers of a killed start, by exact name.
  for _r_f in "$_r_pdir"/out.* "$_r_pdir"/body.* "$_r_pdir"/resp.*; do
    case "${_r_f##*.}" in '' | *[!0-9]*) continue ;; esac
    if [ -f "$_r_f" ] || [ -L "$_r_f" ]; then rm -f "$_r_f"; fi
  done

  _up_out="$_r_pdir/out.$$"
  (umask 077; set -C; : >"$_up_out") 2>/dev/null || { _up_out=""; return 0; }

  # The stamp goes down BEFORE the child starts: a hung or failed run is not
  # retried before the 4 hours are over.
  printf '%s\n' "$_r_now" | aionas_write_atomic "$(aionas_savings_dir)/usage-probe.last" || return 0

  # Job control makes the background child the leader of its own process group
  # (pgid = its pid), so a timeout or an oversize result can stop every process
  # it started, not just the first one.
  set -m 2>/dev/null
  ( cd "$_r_pdir" && aionas_up_launch "$_r_bin" ) </dev/null >"$_up_out" 2>/dev/null &
  _up_pid=$!
  set +m 2>/dev/null

  _r_limit=$AIONAS_UP_TIMEOUT
  case "${AIONAS_USAGE_PROBE_TIMEOUT:-}" in
    '' | *[!0-9]*) ;;
    *) if [ "$AIONAS_USAGE_PROBE_TIMEOUT" -ge 1 ] && [ "$AIONAS_USAGE_PROBE_TIMEOUT" -le "$AIONAS_UP_TIMEOUT" ]; then _r_limit=$AIONAS_USAGE_PROBE_TIMEOUT; fi ;;
  esac
  _r_t0=$(date +%s)
  while kill -0 "$_up_pid" 2>/dev/null; do
    # Whole seconds: "more than the limit" means at least the limit has passed.
    if [ $(($(date +%s) - _r_t0)) -gt "$_r_limit" ]; then
      # Too slow: stop it and send nothing; partial output is never parsed.
      aionas_up_cleanup
      aionas_up_health child_timeout
      return 0
    fi
    # Too much output: stop it now, so a flooding child cannot fill the disk
    # before the timeout. Counted as a result that was too large.
    _r_size=$(wc -c <"$_up_out" 2>/dev/null | tr -d ' ')
    if aionas_is_uint "${_r_size:-x}" && [ "$_r_size" -gt "$AIONAS_UP_MAX_BYTES" ]; then
      aionas_up_cleanup
      aionas_up_too_large
      return 0
    fi
    sleep 0.2 2>/dev/null || sleep 1
  done
  wait "$_up_pid" 2>/dev/null
  _r_rc=$?
  _up_pid=""

  _r_size=$(wc -c <"$_up_out" 2>/dev/null | tr -d ' ')
  aionas_is_uint "${_r_size:-x}" || return 0
  if [ "$_r_size" -gt "$AIONAS_UP_MAX_BYTES" ]; then aionas_up_too_large; return 0; fi
  [ "$_r_rc" = 0 ] || { aionas_up_health child_failed; return 0; }
  # Only a successful /usage is sent: local_command "usage", is_error false and
  # a result string, all at the top level. The text itself is not looked at.
  _r_flat=$(aionas_json_flatten "$_up_out" 2>/dev/null) || return 0
  if [ "$(printf '%s\n' "$_r_flat" | aionas_json_get local_command)" != usage ] ||
    [ "$(printf '%s\n' "$_r_flat" | aionas_json_type local_command)" != s ] ||
    [ "$(printf '%s\n' "$_r_flat" | aionas_json_type is_error)" != b ] ||
    [ "$(printf '%s\n' "$_r_flat" | aionas_json_get is_error)" != false ] ||
    [ "$(printf '%s\n' "$_r_flat" | aionas_json_type result)" != s ]; then
    aionas_up_health not_usage_result
    return 0
  fi
  # The result as Claude Code wrote it: the raw JSON text between the quotes
  # (escapes kept), which goes into the body as it is.
  _r_raw=$(printf '%s\n' "$_r_flat" | aionas_json_get result)
  _r_flat=""
  [ -n "$_r_raw" ] || return 0
  # A raw control character is not valid inside a JSON string: send nothing.
  [ -z "$(printf '%s' "$_r_raw" | LC_ALL=C tr -d '\040-\377')" ] || return 0
  # The text must be valid UTF-8 and use only valid JSON escapes: otherwise the
  # body would not be valid JSON (or not valid text). Send nothing, count it.
  if ! printf '%s' "$_r_raw" | aionas_up_utf8_ok || ! printf '%s\n' "$_r_raw" | aionas_up_escapes_ok; then
    aionas_up_bad_text
    return 0
  fi
  # Size of the text itself (escapes decoded), in bytes; the awk adds one newline.
  _r_len=$(printf '%s\n' "$_r_raw" | aionas_json_unescape | wc -c | tr -d ' ')
  aionas_is_uint "${_r_len:-x}" || return 0
  _r_len=$((_r_len - 1))
  if [ "$_r_len" -gt "$AIONAS_UP_MAX_RESULT" ]; then aionas_up_too_large; return 0; fi
  # The limit guard (AIO-1083, W33-10) keeps the Fable weekly figure of this
  # text locally (usage-probe-fable.last, numbers only; nothing more is sent).
  # The reading lives in lib/limit-guard.sh; the text below goes out unchanged.
  if . "$AIONAS_LIB/limit-guard.sh" 2>/dev/null; then
    printf '%s\n' "$_r_raw" | aionas_json_unescape | aionas_lg_fable_record >/dev/null 2>&1
  fi
  _r_now=$(aionas_now)
  _r_observed=$(aionas_up_iso "$_r_now")
  [ -n "$_r_observed" ] || return 0

  _r_who=""
  [ -n "$_r_acct" ] && _r_who=",\"account_uuid\":\"$_r_acct\""
  [ -n "$_r_org" ] && _r_who="$_r_who,\"organization_uuid\":\"$_r_org\""
  [ -n "$_r_orgname" ] && _r_who="$_r_who,\"organization_name\":\"$_r_orgname\""
  _r_ver=$(aionas_up_bin_version "$_r_bin")
  [ -n "$_r_ver" ] && _r_who="$_r_who,\"claude_version\":\"$_r_ver\""
  _up_body="$_r_pdir/body.$$"
  _up_resp="$_r_pdir/resp.$$"
  printf '{"tool":"claude_code","source":"usage_cmd","observed_at":"%s"%s,"windows":[{"kind":"weekly_all","window_minutes":10080}],"usage_raw":"%s"}' \
    "$_r_observed" "$_r_who" "$_r_raw" >"$_up_body"
  _r_raw=""
  if aionas_http POST /cc-quota/v1/samples "$_up_body" "$_up_resp" >/dev/null 2>&1; then
    aionas_up_health ok ok
  else
    aionas_up_health send_failed
  fi
  return 0
}
