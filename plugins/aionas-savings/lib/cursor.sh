# aionas-savings: Cursor through the plugin's hooks (wave 34, lane P4, AIO-1144).
# Sourced by hooks/cursor-report.sh and hooks/cursor-wrapper-removal.sh (not by
# aionas.sh). POSIX sh; also bash 3.2 and Git Bash. No jq, no python.
#
# What this does
#   1. REPORT. On Cursor's Stop hook the plugin sends the turn the way the one
#      install's reporter (aionas-cursor-hooks-reporter.sh, metadata mode) sends
#      it today: POST /otel/cursor/hooks with the enrollment alias. It is a bash
#      PORT of the reporter's allow-list, not a run of the installed script, so
#      the plugin sees the real HTTP status (the install's reporter hides it) and
#      the call is the one-line aionas_http form the egress manifest lists.
#      Dedupe is the server's: the body carries the same conversation_id,
#      generation_id and event as the reporter's, so a turn that both the old
#      wrapper and the plugin report is one row.
#   2. MARKER. After the first report the server answers 200 to, the file
#      savings/cursor-reached is created (the installer only checks that it
#      exists; absent, unreadable or anything else means "not reached" and the
#      installer keeps its wrapper).
#   3. REMOVAL (behind the cursor_wrapper_removal switch, only with the marker):
#      our entry in ~/.cursor/hooks.json and the two wrapper scripts the install
#      wrote, by exact name. Every other hook of the member stays.
#
# What leaves this computer (metadata only, an allow-list, fail closed against
# an unknown Cursor field): event, session_id, conversation_id, generation_id,
# model, timestamp_unix_nano, tool_name, input_tokens, output_tokens, cache_read_tokens,
# cache_write_tokens, model_id, reasoning_effort, status, cursor_version. Never
# read, never sent: prompt, response, user_email, workspace_roots,
# transcript_path, tool input or output. A value that is not a plain token or
# number is left out.

AIONAS_CURSOR_SPOOL_MAX=50
AIONAS_CURSOR_REPLAY_MAX=2

# aionas_cursor_reached_file: the marker the installer looks for.
aionas_cursor_reached_file() { echo "$(aionas_savings_dir)/cursor-reached"; }

# aionas_cursor_reached: exit 0 when the marker exists as a plain file.
aionas_cursor_reached() {
  _cu_f=$(aionas_cursor_reached_file)
  [ -f "$_cu_f" ] && [ ! -L "$_cu_f" ]
}

# aionas_cursor_mark_reached: create the marker (one line, the epoch). Exit 0
# when it exists afterwards.
aionas_cursor_mark_reached() {
  aionas_cursor_reached && return 0
  aionas_mkdir "$(aionas_savings_dir)" || return 1
  aionas_now | aionas_write_atomic "$(aionas_cursor_reached_file)"
}

# aionas_cursor_body NOW_NS (flattened Cursor payload on stdin): the report
# body on stdout, exit 0; exit 1 and nothing printed when there is nothing
# reportable (no model, an empty or invalid payload). Fixed key order. The
# values are checked one by one; a field that does not look like what it is
# goes missing (never 0, never a guess), so the output needs no escaping.
aionas_cursor_body() {
  awk -F '\t' -v ts="$1" '
    function okid(v) { return v ~ /^[A-Za-z0-9._:-]+$/ && length(v) <= 128 }
    function okname(v) { return v ~ /^[A-Za-z0-9._:\/+-]+$/ && length(v) <= 128 }
    function okuint(v) { return v ~ /^[0-9]+$/ && length(v) <= 15 }
    function oknum(v) { return v ~ /^[0-9]+([.][0-9]+)?$/ && length(v) <= 20 }
    function str(k, v) { return "\"" k "\":\"" v "\"" }
    function add(x) { b = b (b == "" ? "" : ",") x }
    $1 == "" { next }
    $2 == "s" { s[$1] = $3 }
    $2 == "n" { n[$1] = $3 }
    # model_params is a list of {id, value} (or an object): only the effort is read.
    $1 ~ /^model_params[.][0-9]+[.]id$/ && $2 == "s" && $3 == "reasoning_effort" { p = $1; sub(/[.]id$/, "", p); effort_at = p }
    END {
      model = ""
      if (("model" in s) && okname(s["model"])) model = s["model"]
      else if (("model_id" in s) && okname(s["model_id"])) model = s["model_id"]
      if (model == "") exit 1
      eff = ""
      if (effort_at != "" && ((effort_at ".value") in s)) eff = s[effort_at ".value"]
      else if ("model_params.reasoning_effort" in s) eff = s["model_params.reasoning_effort"]
      add(str("event", "stop"))
      if (("session_id" in s) && okid(s["session_id"])) add(str("session_id", s["session_id"]))
      if (("conversation_id" in s) && okid(s["conversation_id"])) add(str("conversation_id", s["conversation_id"]))
      if (("generation_id" in s) && okid(s["generation_id"])) add(str("generation_id", s["generation_id"]))
      add(str("model", model))
      add("\"timestamp_unix_nano\":" ts)
      if (("tool_name" in s) && okid(s["tool_name"])) add(str("tool_name", s["tool_name"]))
      if (("input_tokens" in n) && okuint(n["input_tokens"])) add("\"input_tokens\":" n["input_tokens"])
      if (("output_tokens" in n) && okuint(n["output_tokens"])) add("\"output_tokens\":" n["output_tokens"])
      if (("cache_read_tokens" in n) && okuint(n["cache_read_tokens"])) add("\"cache_read_tokens\":" n["cache_read_tokens"])
      if (("cache_write_tokens" in n) && okuint(n["cache_write_tokens"])) add("\"cache_write_tokens\":" n["cache_write_tokens"])
      if (("model_id" in s) && okname(s["model_id"])) add(str("model_id", s["model_id"]))
      if (eff != "" && okid(eff)) add(str("reasoning_effort", eff))
      if (("status" in s) && okid(s["status"])) add(str("status", s["status"]))
      if (("cursor_version" in s) && okid(s["cursor_version"])) add(str("cursor_version", s["cursor_version"]))
      if (("cost_usd" in n) && oknum(n["cost_usd"])) add("\"cost_usd\":" n["cost_usd"])
      printf "{%s}", b
    }'
}

# --- the spool: a report the gateway did not take is kept and tried again ------

_aionas_cu_spool_dir() { echo "$(aionas_savings_dir)/cursor-spool"; }

# _aionas_cu_bind: a short number naming the gateway and the key a report was
# made for (a checksum, never the key), so a report is never replayed to
# another gateway or under another key.
_aionas_cu_bind() {
  { aionas_enroll_gateway 2>/dev/null; tr -d '\r\n' <"$(aionas_agent_dir)/credential" 2>/dev/null; } | cksum | awk '{ print $1 }'
}

# aionas_cursor_spool_add BODY_FILE: keep a copy (the body is metadata only).
# At most AIONAS_CURSOR_SPOOL_MAX files; the oldest go first, by exact name.
aionas_cursor_spool_add() {
  _cs_d=$(_aionas_cu_spool_dir)
  aionas_mkdir "$_cs_d" || return 1
  _cs_b=$(_aionas_cu_bind)
  [ -n "$_cs_b" ] || return 1
  _cs_n="$_cs_d/$(printf '%012d' "$(aionas_now)")-$$-${RANDOM:-0}-b$_cs_b.json"
  aionas_write_atomic "$_cs_n" <"$1" || return 1
  aionas_local_count cursor_spooled
  _cs_c=0
  for _cs_f in "$_cs_d"/*.json; do [ -f "$_cs_f" ] && _cs_c=$((_cs_c + 1)); done
  for _cs_f in "$_cs_d"/*.json; do
    [ "$_cs_c" -gt "$AIONAS_CURSOR_SPOOL_MAX" ] || break
    [ -f "$_cs_f" ] || continue
    rm -f "$_cs_f"
    _cs_c=$((_cs_c - 1))
    aionas_local_count cursor_dropped
  done
  return 0
}

# _aionas_cu_post BODY_FILE: send one body. Prints the HTTP status. A 200 is
# the one that counts as reached: the marker is created here.
_aionas_cu_post() {
  _cp_o=$(umask 077 && mktemp "$(aionas_savings_dir)/.cursor-out.XXXXXX" 2>/dev/null) || { echo 000; return 1; }
  _cp_c=$(aionas_http POST /otel/cursor/hooks "$1" "$_cp_o")
  rm -f "$_cp_o"
  case "$_cp_c" in
    200) aionas_cursor_mark_reached; aionas_local_count cursor_reported ;;
  esac
  echo "$_cp_c"
  [ "$_cp_c" = 200 ]
}

# aionas_cursor_replay MAX: send up to MAX kept reports of this gateway and key,
# oldest first. A 200 removes the file; 400, 413 and 422 can never succeed, so
# that file is dropped (counted); anything else stops the replay (exit 1).
aionas_cursor_replay() {
  _cy_d=$(_aionas_cu_spool_dir)
  [ -d "$_cy_d" ] || return 0
  _cy_b=$(_aionas_cu_bind)
  _cy_n=0
  for _cy_f in "$_cy_d"/*-b"$_cy_b".json; do
    [ -f "$_cy_f" ] || continue
    [ "$_cy_n" -lt "$1" ] || return 0
    _cy_n=$((_cy_n + 1))
    if [ "$(wc -c <"$_cy_f" 2>/dev/null | tr -d ' ')" -gt 8192 ] 2>/dev/null; then rm -f "$_cy_f"; continue; fi
    _cy_c=$(_aionas_cu_post "$_cy_f")
    case "$_cy_c" in
      200) rm -f "$_cy_f" ;;
      400 | 413 | 422) rm -f "$_cy_f"; aionas_local_count cursor_dropped ;;
      *) return 1 ;;
    esac
  done
  return 0
}

# aionas_cursor_report PAYLOAD: one Stop payload from Cursor. Never prints,
# never blocks for more than the three 5 s calls, exit 0 always.
aionas_cursor_report() {
  _cr_flat=$(printf '%s' "$1" | aionas_json_flatten 2>/dev/null) || return 0
  _cr_ev=$(printf '%s\n' "$_cr_flat" | aionas_json_get hook_event_name 2>/dev/null | tr 'A-Z' 'a-z')
  [ "$_cr_ev" = stop ] || return 0
  aionas_enroll_has_alias || return 0
  aionas_enroll_gateway >/dev/null 2>&1 || return 0
  _cr_dir=$(aionas_savings_dir)
  aionas_mkdir "$_cr_dir" || return 0
  _cr_bf=$(umask 077 && mktemp "$_cr_dir/.cursor-report.XXXXXX" 2>/dev/null) || return 0
  # Whole seconds as nanoseconds: Cursor sends no time, and the server's row id
  # is the turn's generation id, so the time is only the row's stamp.
  if ! printf '%s\n' "$_cr_flat" | aionas_cursor_body "$(aionas_now)000000000" >"$_cr_bf"; then
    rm -f "$_cr_bf"
    return 0
  fi
  _cr_lock=0
  aionas_lock_try cursor-report 30 && _cr_lock=1
  _cr_ok=1
  if [ "$_cr_lock" = 1 ]; then aionas_cursor_replay "$AIONAS_CURSOR_REPLAY_MAX" || _cr_ok=0; fi
  if [ "$_cr_ok" = 1 ]; then
    _cr_c=$(_aionas_cu_post "$_cr_bf")
    case "$_cr_c" in
      200) ;;
      400 | 413 | 422) aionas_local_count cursor_dropped ;;
      *) aionas_cursor_spool_add "$_cr_bf" ;;
    esac
  else
    # The gateway just refused an older report: no second failing call.
    aionas_cursor_spool_add "$_cr_bf"
  fi
  rm -f "$_cr_bf"
  [ "$_cr_lock" = 1 ] && aionas_lock_release cursor-report
  return 0
}

# aionas_cursor_plan_trigger: what the install's wrapper did after every turn:
# the plan collector looks at Cursor's plan (it throttles itself to once per 30
# minutes and prints nothing). Detached, nothing waited for. Only the installed
# script in ~/.aionas/agent/tools, only by that exact name, never from PATH;
# bash at /bin/bash, PowerShell at its fixed path (as the install's own hook).
aionas_cursor_plan_trigger() {
  _ct_t="$(aionas_agent_dir)/tools"
  if [ "$(aionas_os)" = windows ]; then
    _ct_p="$_ct_t/aionas-plan-usage.ps1"
    [ -f "$_ct_p" ] && [ ! -L "$_ct_p" ] || return 0
    (trap '' HUP; exec "${AIONAS_POWERSHELL:-/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}" \
      -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$_ct_p" cursor-turn </dev/null >/dev/null 2>&1) &
  else
    _ct_p="$_ct_t/aionas-plan-usage.sh"
    [ -f "$_ct_p" ] && [ ! -L "$_ct_p" ] || return 0
    (trap '' HUP; exec "${AIONAS_BASH:-/bin/bash}" "$_ct_p" cursor-turn </dev/null >/dev/null 2>&1) &
  fi
  return 0
}

# --- the wrapper removal -----------------------------------------------------

# aionas_cursor_hooks_json: Cursor's hooks file.
aionas_cursor_hooks_json() { echo "$(aionas_home)/.cursor/hooks.json"; }

# The two wrapper scripts the one install writes (by exact name, never a glob).
aionas_cursor_wrapper_files() {
  echo "$(aionas_agent_dir)/cursor-hook.sh"
  echo "$(aionas_agent_dir)/cursor-hook.ps1"
}

# _aionas_cu_markers: the wrapper paths as a command in hooks.json can spell
# them: slashes (a JSON "\\" is one), lower case, no drive prefix.
_aionas_cu_markers() {
  aionas_cursor_wrapper_files | tr '\\' '/' | tr 'A-Z' 'a-z' | sed -e 's|^[a-z]:/||' -e 's|^/[a-z]/||' | tr '\n' ' '
}

# _aionas_cu_scan MODE FILE: scan hooks.json for the wrapper's entry (an
# element of an array whose "command" string names a wrapper script).
#   has   exit 0 when there is one, 10 when there is none
#   cut   print the file without those elements (exit 0), 10 when none
# Exit 2 invalid or unbalanced JSON, 3 a wrapper script named anywhere else
# (another key, not an array element): the file is left alone. Every other
# byte stays as it was.
_aionas_cu_scan() {
  MK=$(_aionas_cu_markers) MODE=$1 LC_ALL=C awk '
    function isws(c) { return c == " " || c == "\t" || c == "\n" || c == "\r" }
    function norm(s) { gsub(/\\\\/, "/", s); gsub(/\\\//, "/", s); gsub(/\\/, "/", s); return tolower(s) }
    function hit(v,   i) { v = norm(v); for (i = 1; i <= nm; i++) if (m[i] != "" && index(v, m[i]) > 0) return 1; return 0 }
    { t = t (NR > 1 ? "\n" : "") $0 }
    END {
      nm = split(ENVIRON["MK"], m, " ")
      n = length(t); depth = 0; i = 1; nr = 0
      while (i <= n) {
        c = substr(t, i, 1)
        if (c == "\"") {
          j = i + 1
          while (j <= n) { d = substr(t, j, 1); if (d == "\\") { j += 2; continue } if (d == "\"") break; j++ }
          if (j > n) exit 2
          sv = substr(t, i + 1, j - i - 1)
          k = j + 1; while (k <= n && isws(substr(t, k, 1))) k++
          if (substr(t, k, 1) == ":") { key[depth] = sv }
          else if (hit(sv)) {
            if (depth >= 2 && typ[depth] == "{" && key[depth] == "command" && typ[depth - 1] == "[") mk[depth] = 1
            else exit 3
          }
          i = j + 1; continue
        }
        if (c == "{" || c == "[") { depth++; typ[depth] = c; st[depth] = i; key[depth] = ""; mk[depth] = 0 }
        else if (c == "}" || c == "]") {
          if (depth < 1) exit 2
          if (typ[depth] == "{" && mk[depth]) { nr++; rs[nr] = st[depth]; re[nr] = i }
          depth--
        }
        i++
      }
      if (depth != 0) exit 2
      if (nr == 0) exit 10
      if (ENVIRON["MODE"] == "has") exit 0
      for (r = nr; r >= 1; r--) {
        s = rs[r]; e = re[r]; len = length(t)
        p = s - 1; while (p >= 1 && isws(substr(t, p, 1))) p--
        q = e + 1; while (q <= len && isws(substr(t, q, 1))) q++
        pc = substr(t, p, 1); qc = substr(t, q, 1)
        if (pc == ",") t = substr(t, 1, p - 1) substr(t, e + 1)
        else if (qc == ",") { q++; while (q <= len && isws(substr(t, q, 1))) q++; t = substr(t, 1, s - 1) substr(t, q) }
        else if (pc == "[" && qc == "]") t = substr(t, 1, p) substr(t, q)
        else exit 3
      }
      printf "%s", t
      exit 0
    }' "$2"
}

# _aionas_cu_command_count FLAT: how many array elements have a "command".
_aionas_cu_command_count() { awk -F '\t' '$1 ~ /(^|[.])command$/ && $2 == "s" { c++ } END { print c + 0 }'; }

# aionas_cursor_hooks_remove FILE: take our entry out of Cursor's hooks file,
# keeping every other hook. All or nothing, same mode, a backup first
# (savings/backup/hooks.json.<epoch>, the 3 newest kept), written only if the
# file is unchanged since it was read (the guard of the settings editor), a
# symlinked file replaced at its target. Exit 0 removed, 10 nothing to remove
# (or no file), 2 invalid JSON, 3 a shape this does not touch, 1 not written.
aionas_cursor_hooks_remove() {
  _ch_f=$1
  [ -e "$_ch_f" ] || return 10
  if [ -L "$_ch_f" ]; then
    _ch_l=$(readlink "$_ch_f" 2>/dev/null) || return 1
    case "$_ch_l" in /*) ;; *) _ch_l="$(dirname "$_ch_f")/$_ch_l" ;; esac
    [ ! -L "$_ch_l" ] && [ -f "$_ch_l" ] || return 1
    _ch_f=$_ch_l
  fi
  [ -f "$_ch_f" ] || return 1
  aionas_mkdir "$(aionas_savings_dir)" || return 1
  _ch_new=$(mktemp "$(dirname "$_ch_f")/.aionas-tmp.XXXXXX" 2>/dev/null) || return 1
  _ch_fp=$(aionas_unused_fp "$_ch_f")
  _aionas_cu_scan cut "$_ch_f" >"$_ch_new"
  _ch_rc=$?
  if [ $_ch_rc -ne 0 ]; then
    rm -f "$_ch_new"
    [ $_ch_rc -eq 10 ] || _aionas_settings_log del-hook "$_ch_f" "rc$_ch_rc" hooks stop
    return $_ch_rc
  fi
  # The file ended with a newline: so does the new one (the scan reads lines).
  [ -n "$(tail -c 1 "$_ch_f" 2>/dev/null)" ] || printf '\n' >>"$_ch_new"
  # Belt: valid JSON, our entry gone, and exactly the removed elements fewer.
  _ch_a=$(aionas_json_flatten "$_ch_f" 2>/dev/null) || { rm -f "$_ch_new"; return 2; }
  _ch_b=$(aionas_json_flatten "$_ch_new" 2>/dev/null) || { rm -f "$_ch_new"; _aionas_settings_log del-hook "$_ch_f" rc2 hooks stop; return 2; }
  if _aionas_cu_scan has "$_ch_new" >/dev/null 2>&1 ||
    [ "$(printf '%s\n' "$_ch_a" | _aionas_cu_command_count)" -le "$(printf '%s\n' "$_ch_b" | _aionas_cu_command_count)" ]; then
    rm -f "$_ch_new"
    _aionas_settings_log del-hook "$_ch_f" refused hooks stop
    return 3
  fi
  _ch_mode=$(stat -c %a "$_ch_f" 2>/dev/null || stat -f %Lp "$_ch_f" 2>/dev/null)
  _aionas_settings_pre_swap "$_ch_f"
  _aionas_settings_backup "$_ch_f" || { rm -f "$_ch_new"; return 1; }
  if [ "$(aionas_unused_fp "$_ch_f")" != "$_ch_fp" ]; then
    rm -f "$_ch_new"
    _aionas_settings_log del-hook "$_ch_f" changed_since_read hooks stop
    return 1
  fi
  mv -f "$_ch_new" "$_ch_f" || { rm -f "$_ch_new"; return 1; }
  case "$_ch_mode" in [0-7][0-7][0-7]) chmod "$_ch_mode" "$_ch_f" 2>/dev/null ;; esac
  aionas_local_count settings_applied
  aionas_local_count settings_applied.hooks
  _aionas_settings_log del-hook "$_ch_f" changed hooks stop
  return 0
}

# aionas_cursor_wrapper_remove: remove the install's Cursor wrapper: its entry
# in ~/.cursor/hooks.json, then its two scripts by exact name. Only with the
# switch on AND the marker; the caller checks both. Records the outcome for the
# health report (rollout.cursor_wrapper_removal: on with the item names that
# were removed, or failed with a code) and counts it locally. Exit 0 when the
# wrapper is gone or was never there, 1 when something is left for next time.
aionas_cursor_wrapper_remove() {
  _cw_hj=$(aionas_cursor_hooks_json)
  _cw_items=""
  _cw_sh="$(aionas_agent_dir)/cursor-hook.sh"
  _cw_ps="$(aionas_agent_dir)/cursor-hook.ps1"
  _cw_has=1
  if [ -e "$_cw_hj" ]; then
    _aionas_cu_scan has "$_cw_hj" >/dev/null 2>&1
    case $? in
      0) _cw_has=0 ;;
      10) _cw_has=1 ;;
      *)
        # Invalid JSON or a shape this does not touch: nothing is removed, and
        # the scripts stay, because hooks.json may still point at them.
        aionas_health_set rollout.cursor_wrapper_removal failed - "$(aionas_now)" hooks_unreadable ""
        return 1
        ;;
    esac
  fi
  if [ "$_cw_has" = 0 ]; then
    aionas_cursor_hooks_remove "$_cw_hj"
    case $? in
      0) _cw_items="hooks.json" ;;
      10) ;;
      1) aionas_health_set rollout.cursor_wrapper_removal failed - "$(aionas_now)" hooks_not_written ""; return 1 ;;
      *) aionas_health_set rollout.cursor_wrapper_removal failed - "$(aionas_now)" hooks_unreadable ""; return 1 ;;
    esac
  fi
  if [ -f "$_cw_sh" ]; then rm -f "$_cw_sh" && _cw_items="${_cw_items:+$_cw_items,}cursor-hook.sh"; fi
  if [ -f "$_cw_ps" ]; then rm -f "$_cw_ps" && _cw_items="${_cw_items:+$_cw_items,}cursor-hook.ps1"; fi
  if [ -n "$_cw_items" ]; then
    aionas_local_count cursor_wrapper_removed
    aionas_health_set rollout.cursor_wrapper_removal on - "$(aionas_now)" - "$_cw_items"
  fi
  return 0
}
