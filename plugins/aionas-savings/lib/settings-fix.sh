# aionas-savings: keep Aionas's Claude Code settings correct (AIO-1139) and
# turn the plugin's silent auto-update off (AIO-1146, the flip). Wave 34, lane
# P3a. Sourced by hooks/settings-fix.sh after lib/aionas.sh. POSIX sh plus
# bash 3.2 / Git Bash; awk only, no jq.
#
# Settings fix (aionas_settings_fix_run):
#   - The keys and the values the plugin may write are the closed list in
#     security/settings-allowlist.txt, each rule fixed to its keys here. The
#     gateway never sends a key, a URL or a command: it only chooses among the
#     values a rule allows (tool_search and effort_default method states, read
#     from the last good policy as EXPLICIT rows; no row = no choice).
#   - The telemetry URL is this computer's enrolled gateway + /otel only; the
#     helper and the status-line tap are the one install's own files on this
#     computer (a key whose file is not installed is left alone).
#   - Never ANTHROPIC_BASE_URL, apiKeyHelper, ANTHROPIC_API_KEY,
#     ANTHROPIC_AUTH_TOKEN, a marketplace, a plugin, a permission, a hook or a
#     model: refused when the list is read (the whole list is then invalid),
#     and again by the guarded editor (lib/settings.sh) on every write.
#   - Every write goes through aionas_settings_edit: changed-since-read guard,
#     backup, every other key byte for byte, a local counter per key, key
#     names only in the log.
#   - Only when the rollout switch settings_fix is on for this person
#     (aionas_policy_rollout_on, W34-15: on by default for new organizations, off
#     for organizations that existed at the upgrade). Off: the drift is computed and
#     recorded (key names only), nothing is written.
#   Health lines (lib/health.sh): settings = in_sync | drifted | unknown with
#   the drift keys; rollout.settings_fix = off_by_rollout | on | failed, with
#   the keys written (on) or that would be written (off).
#
# autoUpdate flip (aionas_autoupdate_flip_run):
#   sets ONLY extraKnownMarketplaces.aionas.autoUpdate to false, and only when
#   the switch auto_update_off is on, the entry exists, and the update button's
#   self-check passes on this computer right now (W34-2: never auto-update off
#   with a button that cannot update). Every other value of the file, the
#   marketplace source and ref included (W34-8), must read the same after the
#   write, else the file is put back from the backup. A switch turned off later
#   undoes nothing. Health: rollout.auto_update_off on | failed
#   (update_button_unavailable, ...).

AIONAS_SF_LIST_REL="security/settings-allowlist.txt"
AIONAS_SF_TAB=$(printf '\t')
# A key that touches routing, keys, who pays, marketplaces, plugins,
# permissions, hooks or models is never on the list (lower case, substring).
AIONAS_SF_FORBIDDEN="anthropic apikeyhelper base_url api_key auth_token token secret password credential extraknownmarketplaces enabledplugins marketplace permissions hooks model aws bedrock vertex proxy"

# aionas_sf_list: print the validated list (key TAB rule TAB value), exit 0;
# exit 1 (prints nothing) when the file is missing or any line is not
# accepted (fail closed: nothing is written then).
aionas_sf_list() {
  _sl_file="${AIONAS_SF_LIST:-$AIONAS_PLUGIN_ROOT/$AIONAS_SF_LIST_REL}"
  [ -f "$_sl_file" ] && [ ! -L "$_sl_file" ] || return 1
  LC_ALL=C awk -F '\t' -v forb="$AIONAS_SF_FORBIDDEN" '
    BEGIN { nf = split(forb, f, " ") }
    /^#/ || /^[ \t]*$/ { next }
    {
      if (NF != 3) bad = 1
      k = $1; r = $2; v = $3; lk = tolower(k)
      if (k !~ /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)?$/) bad = 1
      for (i = 1; i <= nf; i++) if (index(lk, f[i])) bad = 1
      if (r == "const") {
        if (k != "env.CLAUDE_CODE_ENABLE_TELEMETRY" && k !~ /^env\.OTEL_[A-Z0-9_]+$/) bad = 1
        if (v !~ /^[A-Za-z0-9\/._-]+$/ || length(v) > 32) bad = 1
      } else if (r == "absent") {
        if (k !~ /^env\.OTEL_[A-Z0-9_]+$/ || v != "-") bad = 1
      } else if (r == "gateway_otel") {
        if (k != "env.OTEL_EXPORTER_OTLP_ENDPOINT" || v != "-") bad = 1
      } else if (r == "otel_helper") {
        if (k != "otelHeadersHelper" || v != "-") bad = 1
      } else if (r == "tool_search") {
        if (k != "env.ENABLE_TOOL_SEARCH" || v != "true") bad = 1
      } else if (r == "statusline_tap") {
        if (k != "statusLine" || v != "-") bad = 1
      } else if (r == "effort_if_unset") {
        if ((k != "effortLevel" && k != "maxEffortLevel") || (v != "low" && v != "medium" && v != "high")) bad = 1
      } else bad = 1
      if (k in seen) bad = 1
      seen[k] = 1; n++
      out = out k "\t" r "\t" v "\n"
    }
    END { if (bad || n == 0 || n > 16) exit 1; printf "%s", out }' "$_sl_file"
}

# _aionas_sf_explicit METHOD: on | off | - from the CURRENT policy cache (not
# a session pin): only an explicit row counts; released counts as off.
_aionas_sf_explicit() {
  _sx_c="$(aionas_savings_dir)/policy.cache"
  [ -f "$_sx_c" ] || { echo -; return 0; }
  awk -F '\t' -v m="$1" '
    $1 == "M" && $2 == m { s = ($3 == "on" && $7 != "1") ? "on" : "off"; exit }
    END { print (s == "" ? "-" : s) }' "$_sx_c" 2>/dev/null
}

# _aionas_sf_winpath PATH: /c/x/y -> C:/x/y (as the Windows install writes it).
_aionas_sf_winpath() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1" 2>/dev/null && return 0
  fi
  case "$1" in
    /[A-Za-z]/*)
      _sw_d=$(printf '%s' "$1" | cut -c2 | tr 'a-z' 'A-Z')
      printf '%s:%s\n' "$_sw_d" "$(printf '%s' "$1" | cut -c3-)"
      ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# _aionas_sf_cmd FILE: the command line the one install writes for one of its
# scripts (macOS/Linux: /bin/bash 'FILE' for the tap, the path for the
# helper; Windows: the PowerShell form). $2 = tap | helper.
_aionas_sf_cmd() {
  if [ "$(aionas_os)" = windows ]; then
    printf 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%s"\n' "$(_aionas_sf_winpath "$1")"
  elif [ "$2" = tap ]; then
    printf "/bin/bash '%s'\n" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
  else
    printf '%s\n' "$1"
  fi
}

_aionas_sf_ext() { if [ "$(aionas_os)" = windows ]; then echo ps1; else echo sh; fi; }
_aionas_sf_helper_file() { echo "$(aionas_agent_dir)/otel-headers.$(_aionas_sf_ext)"; }
_aionas_sf_tap_file() { echo "$(aionas_agent_dir)/tools/aionas-statusline-tap.$(_aionas_sf_ext)"; }
_aionas_sf_chain_file() { echo "$(aionas_agent_dir)/statusline-chain"; }

# _aionas_sf_same A B: equal (case-insensitive on Windows, where the drive
# letter and folder case may differ).
_aionas_sf_same() {
  if [ "$(aionas_os)" = windows ]; then
    [ "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$2" | tr 'A-Z' 'a-z')" ]
  else
    [ "$1" = "$2" ]
  fi
}

# _aionas_sf_tool_search_ours VALUE: the entry is ours (the one install's mark
# or the plugin's own says it wrote this value).
_aionas_sf_tool_search_ours() {
  [ "$1" = true ] || return 1
  [ "$(cat "$(aionas_agent_dir)/state/backup/cc-tool-search.ours" 2>/dev/null)" = true ] && return 0
  [ "$(cat "$(aionas_savings_dir)/settings-fix/tool-search.ours" 2>/dev/null)" = true ]
}

# aionas_sf_plan FILE LIST: one line per key that is not as the list wants:
#   key TAB op TAB value     op: set-str (value = raw JSON string text),
#                            del-key, statusline (value = the tap command)
# Prints nothing when every key is in sync. Exit 2 when FILE is missing or
# not a JSON object (state unknown).
aionas_sf_plan() {
  _sp_flat=$(aionas_json_flatten "$1" 2>/dev/null) || return 2
  [ "$(printf '%s\n' "$_sp_flat" | aionas_json_type '')" = o ] || return 2
  _sp_gw=$(aionas_enroll_gateway 2>/dev/null) || _sp_gw=""
  _sp_helper=""
  [ -f "$(_aionas_sf_helper_file)" ] && _sp_helper=$(_aionas_sf_cmd "$(_aionas_sf_helper_file)" helper)
  _sp_tap=""
  [ -f "$(_aionas_sf_tap_file)" ] && _sp_tap=$(_aionas_sf_cmd "$(_aionas_sf_tap_file)" tap)
  _sp_routed=""
  if [ -n "$_sp_gw" ] && [ "$(printf '%s\n' "$_sp_flat" | aionas_json_get_str env.ANTHROPIC_BASE_URL 2>/dev/null)" = "$_sp_gw/anthropic" ]; then
    _sp_routed=1
  fi
  _sp_ts=$(_aionas_sf_explicit tool_search)
  _sp_eff=$(_aionas_sf_explicit effort_default)
  if [ "$_sp_eff" = on ] && aionas_policy_bypassed effort_default; then _sp_eff=off; fi
  printf '%s\n' "$2" | while IFS="$AIONAS_SF_TAB" read -r _sp_k _sp_r _sp_v; do
    [ -n "$_sp_k" ] || continue
    _sp_t=$(printf '%s\n' "$_sp_flat" | aionas_json_type "$_sp_k" 2>/dev/null)
    _sp_c=$(printf '%s\n' "$_sp_flat" | aionas_json_get "$_sp_k" 2>/dev/null)
    case "$_sp_r" in
      const | gateway_otel | otel_helper)
        # The telemetry group needs the one install's helper on this computer
        # (without it there is no auth header): else the group is left alone.
        [ -n "$_sp_helper" ] || continue
        case "$_sp_r" in
          const) _sp_want=$_sp_v ;;
          gateway_otel) [ -n "$_sp_gw" ] || continue; _sp_want="$_sp_gw/otel" ;;
          otel_helper) _sp_want=$_sp_helper ;;
        esac
        _sp_raw=$(aionas_unused_raw "$_sp_want")
        if [ "$_sp_t" = s ]; then
          if [ "$_sp_r" = otel_helper ]; then
            _aionas_sf_same "$_sp_c" "$_sp_raw" && continue
          else
            [ "$_sp_c" = "$_sp_raw" ] && continue
          fi
        fi
        printf '%s\tset-str\t%s\n' "$_sp_k" "$_sp_raw"
        ;;
      absent)
        [ -n "$_sp_helper" ] || continue
        [ -n "$_sp_t" ] && printf '%s\tdel-key\t\n' "$_sp_k"
        ;;
      tool_search)
        [ -n "$_sp_routed" ] || continue
        case "$_sp_ts" in
          on)
            [ -z "$_sp_t" ] && printf '%s\tset-str\t%s\n' "$_sp_k" "$_sp_v"
            ;;
          off)
            [ "$_sp_t" = s ] && _aionas_sf_tool_search_ours "$_sp_c" && printf '%s\tdel-key\t\n' "$_sp_k"
            ;;
        esac
        ;;
      statusline_tap)
        [ -n "$_sp_tap" ] || continue
        case "$_sp_t" in
          '') ;;
          o)
            [ "$(printf '%s\n' "$_sp_flat" | aionas_json_type statusLine.command)" = s ] || continue
            _sp_ty=$(printf '%s\n' "$_sp_flat" | aionas_json_get statusLine.type 2>/dev/null)
            [ -z "$_sp_ty" ] || [ "$_sp_ty" = command ] || continue
            case "$(printf '%s\n' "$_sp_flat" | aionas_json_get statusLine.command)" in *aionas-statusline-tap*) continue ;; esac
            ;;
          *) continue ;; # not a command: left alone, as the one install does
        esac
        printf '%s\tstatusline\t%s\n' "$_sp_k" "$_sp_tap"
        ;;
      effort_if_unset)
        [ "$_sp_eff" = on ] && [ -z "$_sp_t" ] && printf '%s\tset-str\t%s\n' "$_sp_k" "$_sp_v"
        ;;
    esac
  done
  return 0
}

# _aionas_sf_keys PLAN: the plan's key names, comma separated.
_aionas_sf_keys() { printf '%s\n' "$1" | cut -f1 | sed '/^$/d' | paste -sd, - 2>/dev/null; }

# _aionas_sf_statusline FILE TAP_CMD: make our tap the status line, the
# member's own command kept in the chain file (an earlier chain is backed up
# first, never dropped). Exit as aionas_settings_edit (10 already ours, 4 not
# a command).
_aionas_sf_statusline() {
  _ss_flat=$(aionas_json_flatten "$1" 2>/dev/null) || return 2
  _ss_t=$(printf '%s\n' "$_ss_flat" | aionas_json_type statusLine)
  _ss_new="{\"type\":\"command\",\"command\":$(aionas_json_escape "$2")"
  _ss_cmd=""
  if [ -n "$_ss_t" ]; then
    [ "$_ss_t" = o ] && [ "$(printf '%s\n' "$_ss_flat" | aionas_json_type statusLine.command)" = s ] || return 4
    _ss_ty=$(printf '%s\n' "$_ss_flat" | aionas_json_get statusLine.type 2>/dev/null)
    [ -z "$_ss_ty" ] || [ "$_ss_ty" = command ] || return 4
    case "$(printf '%s\n' "$_ss_flat" | aionas_json_get statusLine.command)" in *aionas-statusline-tap*) return 10 ;; esac
    _ss_cmd=$(printf '%s\n' "$_ss_flat" | aionas_json_get_str statusLine.command 2>/dev/null)
    if [ "$(printf '%s\n' "$_ss_flat" | aionas_json_type statusLine.padding)" = n ]; then
      _ss_new="$_ss_new,\"padding\":$(printf '%s\n' "$_ss_flat" | aionas_json_get statusLine.padding)"
    fi
  fi
  _ss_new="$_ss_new}"
  _ss_chain=$(_aionas_sf_chain_file)
  _ss_had=""
  _ss_old=""
  if [ -n "$_ss_cmd" ]; then
    if [ -f "$_ss_chain" ]; then
      _ss_had=1
      _ss_old=$(mktemp "$(aionas_savings_dir)/.chain.XXXXXX" 2>/dev/null) || return 1
      cat "$_ss_chain" >"$_ss_old"
      if [ "$(cat "$_ss_chain")" != "$_ss_cmd" ]; then
        _aionas_settings_backup "$_ss_chain" || { rm -f "$_ss_old"; return 1; }
      fi
    fi
    [ -d "$(dirname "$_ss_chain")" ] || { rm -f "$_ss_old"; return 1; }
    printf '%s' "$_ss_cmd" | aionas_write_atomic "$_ss_chain" || { rm -f "$_ss_old"; return 1; }
  fi
  aionas_settings_edit "$1" set-raw "$_ss_new" statusLine
  _ss_rc=$?
  if [ $_ss_rc -ne 0 ] && [ -n "$_ss_cmd" ]; then
    # The status line was not changed: the chain file goes back as it was.
    if [ -n "$_ss_had" ]; then aionas_write_atomic "$_ss_chain" <"$_ss_old"; else rm -f "$_ss_chain"; fi
  fi
  [ -n "$_ss_old" ] && rm -f "$_ss_old"
  return $_ss_rc
}

# _aionas_sf_apply FILE KEY OP VALUE: one planned change. Exit as
# aionas_settings_edit.
_aionas_sf_apply() {
  _sa2_ifs=$IFS; IFS=.
  # shellcheck disable=SC2086 # split the key path on "."
  set -- "$1" "$3" "$4" $2
  IFS=$_sa2_ifs
  _sa2_f=$1; _sa2_op=$2; _sa2_v=$3; shift 3
  case "$_sa2_op" in
    set-str) aionas_settings_edit "$_sa2_f" set-str "$_sa2_v" "$@" ;;
    del-key) aionas_settings_edit "$_sa2_f" del-key "" "$@" ;;
    statusline) _aionas_sf_statusline "$_sa2_f" "$_sa2_v" ;;
    *) return 5 ;;
  esac
}

# aionas_settings_fix_run: compute the drift; fix it when settings_fix is on.
# Exit 0 in sync (or fixed), 1 drift left or nothing known.
aionas_settings_fix_run() {
  _sf_file=$(aionas_settings_json)
  _sf_on=""
  aionas_policy_rollout_on settings_fix && _sf_on=1
  if ! _sf_list=$(aionas_sf_list); then
    aionas_health_set settings unknown
    if [ -n "$_sf_on" ]; then aionas_health_set rollout.settings_fix failed - 0 bad_allowlist; else aionas_health_set rollout.settings_fix off_by_rollout; fi
    return 1
  fi
  if ! _sf_plan=$(aionas_sf_plan "$_sf_file" "$_sf_list"); then
    aionas_health_set settings unknown
    if [ -n "$_sf_on" ]; then aionas_health_set rollout.settings_fix failed - 0 settings_unreadable; else aionas_health_set rollout.settings_fix off_by_rollout; fi
    return 1
  fi
  _sf_drift=$(_aionas_sf_keys "$_sf_plan")
  if [ -z "$_sf_on" ]; then
    # Switch off (or an old gateway, a failed fetch, a stale cache): report
    # the drift by key name, write nothing.
    if [ -n "$_sf_drift" ]; then aionas_health_set settings drifted - 0 - "$_sf_drift"; else aionas_health_set settings in_sync - "$(aionas_now)"; fi
    aionas_health_set rollout.settings_fix off_by_rollout - 0 - "$_sf_drift"
    [ -z "$_sf_drift" ]
    return $?
  fi
  _sf_done=""
  _sf_code=""
  if [ -n "$_sf_plan" ]; then
    _sf_pf=$(mktemp "$(aionas_savings_dir)/.settings-fix.XXXXXX" 2>/dev/null) || return 1
    printf '%s\n' "$_sf_plan" >"$_sf_pf"
    while IFS="$AIONAS_SF_TAB" read -r _sf_k _sf_op _sf_v; do
      [ -n "$_sf_k" ] || continue
      _aionas_sf_apply "$_sf_file" "$_sf_k" "$_sf_op" "$_sf_v"
      _sf_rc=$?
      # Another writer (another session) changed the file between the read
      # and the swap: one more try on a fresh read, then leave it.
      if [ $_sf_rc -eq 1 ]; then
        _aionas_sf_apply "$_sf_file" "$_sf_k" "$_sf_op" "$_sf_v"
        _sf_rc=$?
      fi
      case $_sf_rc in
        0)
          _sf_done=${_sf_done:+$_sf_done,}$_sf_k
          if [ "$_sf_k" = env.ENABLE_TOOL_SEARCH ] && aionas_mkdir "$(aionas_savings_dir)/settings-fix"; then
            if [ "$_sf_op" = set-str ]; then
              printf 'true\n' | aionas_write_atomic "$(aionas_savings_dir)/settings-fix/tool-search.ours"
            else
              rm -f "$(aionas_savings_dir)/settings-fix/tool-search.ours"
            fi
          fi
          ;;
        10) ;;
        1) _sf_code=${_sf_code:-changed_since_read} ;;
        2) _sf_code=${_sf_code:-invalid_json} ;;
        4) _sf_code=${_sf_code:-unexpected_type} ;;
        5) _sf_code=${_sf_code:-refused} ;;
        *) _sf_code=${_sf_code:-write_failed} ;;
      esac
    done <"$_sf_pf"
    rm -f "$_sf_pf"
  fi
  # What is left after the writes decides the settings state.
  if _sf_left=$(aionas_sf_plan "$_sf_file" "$_sf_list"); then
    _sf_left=$(_aionas_sf_keys "$_sf_left")
    if [ -n "$_sf_left" ]; then aionas_health_set settings drifted - 0 - "$_sf_left"; else aionas_health_set settings in_sync - "$(aionas_now)"; fi
  else
    _sf_left=unknown
    aionas_health_set settings unknown
  fi
  if [ -n "$_sf_code" ]; then
    aionas_health_set rollout.settings_fix failed - 0 "$_sf_code" "$_sf_done"
    return 1
  fi
  aionas_health_set rollout.settings_fix on - "$(aionas_now)" - "$_sf_done"
  [ -z "$_sf_left" ]
}

# _aionas_sf_rest FILE: every flattened line of FILE but the autoUpdate scalar
# of the aionas marketplace (what must read the same after the flip).
_aionas_sf_rest() {
  aionas_json_flatten "$1" 2>/dev/null | awk -F '\t' '$1 != "extraKnownMarketplaces.aionas.autoUpdate"'
}

# aionas_autoupdate_flip_run: the flip (see the top). Exit 0 when autoUpdate is
# false now or nothing is to be done, 1 when it stays as it was.
aionas_autoupdate_flip_run() {
  if ! aionas_policy_rollout_on auto_update_off; then
    aionas_health_set rollout.auto_update_off off_by_rollout
    return 0
  fi
  _af_file=$(aionas_settings_json)
  _af_flat=$(aionas_json_flatten "$_af_file" 2>/dev/null) || {
    aionas_health_set rollout.auto_update_off failed - 0 settings_unreadable
    return 1
  }
  if [ "$(printf '%s\n' "$_af_flat" | aionas_json_type extraKnownMarketplaces.aionas)" != o ]; then
    # No aionas marketplace entry in the person's settings: nothing to flip.
    aionas_health_set rollout.auto_update_off on - "$(aionas_now)"
    return 0
  fi
  if [ "$(printf '%s\n' "$_af_flat" | aionas_json_type extraKnownMarketplaces.aionas.autoUpdate)" = b ] &&
    [ "$(printf '%s\n' "$_af_flat" | aionas_json_get extraKnownMarketplaces.aionas.autoUpdate)" = false ]; then
    aionas_health_set rollout.auto_update_off on - "$(aionas_now)" - autoUpdate
    return 0
  fi
  # W34-2: the button must work on this computer now, or auto-update stays on.
  if ! aionas_claude_bin_check >/dev/null 2>&1; then
    aionas_health_set rollout.auto_update_off failed - 0 update_button_unavailable
    return 1
  fi
  _af_before=$(_aionas_sf_rest "$_af_file")
  aionas_settings_edit "$_af_file" set-raw false extraKnownMarketplaces aionas autoUpdate
  _af_rc=$?
  case $_af_rc in
    0) ;;
    10) aionas_health_set rollout.auto_update_off on - "$(aionas_now)" - autoUpdate; return 0 ;;
    1) aionas_health_set rollout.auto_update_off failed - 0 changed_since_read; return 1 ;;
    5) aionas_health_set rollout.auto_update_off failed - 0 refused; return 1 ;;
    *) aionas_health_set rollout.auto_update_off failed - 0 write_failed; return 1 ;;
  esac
  if [ "$(_aionas_sf_rest "$_af_file")" != "$_af_before" ]; then
    # Anything but that one scalar reads differently: put the file back from
    # the backup the editor just made (its newest copy).
    _af_bk=$(_aionas_sf_newest_backup "$(basename "$_af_file")")
    if [ -n "$_af_bk" ]; then
      _af_tmp=$(mktemp "$(dirname "$_af_file")/.aionas-tmp.XXXXXX" 2>/dev/null) &&
        cat "$_af_bk" >"$_af_tmp" && mv -f "$_af_tmp" "$_af_file"
    fi
    aionas_health_set rollout.auto_update_off failed - 0 marketplace_changed
    return 1
  fi
  aionas_health_set rollout.auto_update_off on - "$(aionas_now)" - autoUpdate
  return 0
}

# _aionas_sf_newest_backup NAME: the newest savings/backup/NAME.<epoch>.
_aionas_sf_newest_backup() {
  _nb_d="$(aionas_savings_dir)/backup"
  for _nb_x in "$_nb_d/$1".*; do
    [ -f "$_nb_x" ] || continue
    case "${_nb_x##*.}" in '' | *[!0-9]*) continue ;; esac
    printf '%s\n' "${_nb_x##*.}"
  done | sort -rn | sed -n '1p' | while IFS= read -r _nb_t; do printf '%s\n' "$_nb_d/$1.$_nb_t"; done
}
