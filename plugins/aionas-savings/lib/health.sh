# aionas-savings: this computer's health report (wave 34, foundation F;
# AIO-1142, AIO-1151, AIO-1146). Sourced via aionas.sh.
#
# Each piece of the plugin writes ONE line about itself under
# savings/health/<key> (aionas_health_set), so no lane edits another lane's
# file; the builder reads them all and emits exactly the gateway's G3 body,
# plus a `scripts: {name: version}` map of the refreshed scripts (manifest
# names). A key that was never written reads as null / "unknown", never "ok"
# (F10).
#
# Line (TAB separated): state, version or -, last-ok epoch or 0, code or -,
# items (comma separated names; key names and item names, never values).
# Keys the builder reads:
#   component.collector component.tap component.scanner component.helpers
#   component.<manifest name>   (P2: aionas-plan-usage.sh, aionas-scan-...)
#   settings                    (P3a: in_sync|drifted|unknown, items = drift keys)
#   rollout.<switch>            (owning lane: on|failed, code, items)
#   usage_probe                 (P1c: state = result code, last-ok = when)
#   last_sent.<kind>            (aionas_health_sent KIND, by every sender)
# Derived here, not written by a lane:
#   update      the update-button self-check (lib/claude-bin.sh) and the
#               autoUpdate value / marketplace ref read from settings.json
#   rollout     off_by_rollout whenever the switch is off for the person now
#   last_sent   policy from the cache's fetch time, counters from
#               counters/last_sent, plan from plan-report.last, when no sender
#               recorded one
#
# The report is sent (POST /enroll/v1/health) only when the gateway's last
# good policy lists the capability health_report, at most once a UTC day plus
# once after a change of state (a hash of the body without reported_at, at
# least 10 minutes apart), one try within the 3 s / 5 s limits, never
# blocking. Before it leaves, the whole body passes a client-side check of the
# G3 vocabulary (every string a token, a version, an RFC 3339 time or an item
# name without / \ ~ @ or space; lists capped 16 / 16 / 32; 8 KB); a body that
# fails is dropped and counted locally (health_dropped), never sent.
AIONAS_HEALTH_COMPONENTS="collector tap scanner helpers"
AIONAS_HEALTH_SENT_KINDS="inventory plan retro counters policy sessions git"

_aionas_h_token() { printf '%s\n' "$1" | LC_ALL=C grep -Eq '^[a-z][a-z0-9_.-]{0,47}$'; }
_aionas_h_version() { printf '%s\n' "$1" | LC_ALL=C grep -Eq '^v?[0-9]+(\.[0-9]+){1,3}([-+][A-Za-z0-9.-]{1,24})?$'; }
_aionas_h_item() { printf '%s\n' "$1" | LC_ALL=C grep -Eq '^[A-Za-z0-9_.:-]{1,64}$'; }

_aionas_h_dir() { echo "$(aionas_savings_dir)/health"; }

# aionas_health_set KEY STATE [VERSION] [LAST_OK_EPOCH] [CODE] [ITEMS]: record
# one piece's state. Invalid fields are dropped (a bad version becomes -, a
# bad item is left out), so nothing but names and numbers is ever kept.
aionas_health_set() {
  printf '%s\n' "${1:-}" | LC_ALL=C grep -Eq '^[a-z][a-z0-9_.-]{0,95}$' || return 2
  _aionas_h_token "${2:-}" || return 2
  _hs_v=${3:--}; _aionas_h_version "$_hs_v" || _hs_v=-
  _hs_t=${4:-0}; aionas_is_uint "$_hs_t" || _hs_t=0
  _hs_c=${5:--}; _aionas_h_token "$_hs_c" || _hs_c=-
  _hs_i=""
  _hs_n=0
  _hs_ifs=$IFS; IFS=,
  for _hs_x in ${6:-}; do
    _aionas_h_item "$_hs_x" || continue
    [ $_hs_n -lt 16 ] || break
    _hs_n=$((_hs_n + 1))
    _hs_i=${_hs_i:+$_hs_i,}$_hs_x
  done
  IFS=$_hs_ifs
  aionas_mkdir "$(_aionas_h_dir)" || return 1
  printf '%s\t%s\t%s\t%s\t%s\n' "$2" "$_hs_v" "$_hs_t" "$_hs_c" "$_hs_i" | aionas_write_atomic "$(_aionas_h_dir)/$1"
}

# aionas_health_sent KIND: a sender records that KIND was accepted just now
# (inventory plan retro counters policy sessions git).
aionas_health_sent() {
  case " $AIONAS_HEALTH_SENT_KINDS " in *" ${1:-x} "*) ;; *) return 2 ;; esac
  aionas_health_set "last_sent.$1" sent - "$(aionas_now)"
}

# _aionas_h_field KEY N: field N of the health line KEY (empty when absent).
_aionas_h_field() {
  awk -F '\t' -v n="$2" 'NR == 1 { print $n; exit }' "$(_aionas_h_dir)/$1" 2>/dev/null
}

# _aionas_h_iso EPOCH: RFC 3339 in UTC.
_aionas_h_iso() {
  date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null
}
# _aionas_h_time EPOCH: "time" JSON (null for 0 / not a number).
_aionas_h_time() {
  if aionas_is_uint "${1:-x}" && [ "$1" -gt 0 ]; then printf '"%s"' "$(_aionas_h_iso "$1")"; else printf null; fi
}
_aionas_h_str_or_null() { # VALUE CHECK
  if [ -n "$1" ] && [ "$1" != - ] && "$2" "$1"; then printf '"%s"' "$1"; else printf null; fi
}
_aionas_h_items() { # comma list -> JSON array of valid item names (max 16)
  _hi_o=""; _hi_n=0; _hi_ifs=$IFS; IFS=,
  for _hi_x in $1; do
    _aionas_h_item "$_hi_x" || continue
    [ $_hi_n -lt 16 ] || break
    _hi_n=$((_hi_n + 1)); _hi_o=${_hi_o:+$_hi_o,}"\"$_hi_x\""
  done
  IFS=$_hi_ifs
  printf '[%s]' "$_hi_o"
}

# _aionas_h_component NAME: {"state","version","last_ok_at","code"}.
_aionas_h_component() {
  _hc_s=$(_aionas_h_field "component.$1" 1)
  case "$_hc_s" in ok | missing | stale | failed | unknown) ;; *) _hc_s=unknown ;; esac
  printf '{"state":"%s","version":%s,"last_ok_at":%s,"code":%s}' "$_hc_s" \
    "$(_aionas_h_str_or_null "$(_aionas_h_field "component.$1" 2)" _aionas_h_version)" \
    "$(_aionas_h_time "$(_aionas_h_field "component.$1" 3)")" \
    "$(_aionas_h_str_or_null "$(_aionas_h_field "component.$1" 4)" _aionas_h_token)"
}

# _aionas_h_is_script NAME: a manifest name (a refreshed script or scanner).
_aionas_h_is_script() {
  case "$1" in *.sh | *.ps1 | *.exe | aionas-scan-*) return 0 ;; esac
  return 1
}

_aionas_h_last_sent() {
  _hl_t=$(_aionas_h_field "last_sent.$1" 3)
  if ! aionas_is_uint "${_hl_t:-x}" || [ "$_hl_t" -eq 0 ]; then
    _hl_t=""
    case "$1" in
      policy) _hl_t=$(awk -F '\t' '$1 == "F" { print $2; exit }' "$(aionas_savings_dir)/policy.cache" 2>/dev/null) ;;
      counters) _hl_t=$(cat "$(aionas_savings_dir)/counters/last_sent" 2>/dev/null) ;;
      plan)
        _hl_f="$(aionas_savings_dir)/plan-report.last"
        [ -f "$_hl_f" ] && _hl_t=$(stat -c %Y "$_hl_f" 2>/dev/null || stat -f %m "$_hl_f" 2>/dev/null)
        ;;
    esac
  fi
  _aionas_h_time "$_hl_t"
}

# _aionas_h_marketplace: "<autoUpdate JSON> <ref JSON>" read from settings.json
# (null when there is no entry / no key; the ref is an item name or
# "unlisted_ref" when it has other characters).
_aionas_h_marketplace() {
  _hm_flat=$(aionas_json_flatten "$(aionas_settings_json)" 2>/dev/null)
  _hm_a=null
  if [ "$(printf '%s\n' "$_hm_flat" | aionas_json_type extraKnownMarketplaces.aionas.autoUpdate)" = b ]; then
    _hm_a=$(printf '%s\n' "$_hm_flat" | aionas_json_get extraKnownMarketplaces.aionas.autoUpdate)
  fi
  _hm_r=null
  if [ "$(printf '%s\n' "$_hm_flat" | aionas_json_type extraKnownMarketplaces.aionas.source.ref)" = s ]; then
    _hm_v=$(printf '%s\n' "$_hm_flat" | aionas_json_get extraKnownMarketplaces.aionas.source.ref)
    if _aionas_h_item "$_hm_v"; then _hm_r="\"$_hm_v\""; else _hm_r='"unlisted_ref"'; fi
  fi
  printf '%s %s\n' "$_hm_a" "$_hm_r"
}

# aionas_health_build: the report body (JSON) on stdout.
aionas_health_build() {
  _hb_now=$(aionas_now)
  printf '{"schema":1,"reported_at":"%s"' "$(_aionas_h_iso "$_hb_now")"
  printf ',"plugin_version":%s' "$(_aionas_h_str_or_null "$(aionas_plugin_version)" _aionas_h_version)"
  printf ',"claude_code_version":%s' "$(_aionas_h_str_or_null "$(sed -n '1p' "$(aionas_savings_dir)/update/claude_version" 2>/dev/null)" _aionas_h_version)"
  # components: the four fixed pieces, then every other component.<token>
  printf ',"components":{'
  _hb_sep=""
  _hb_n=0
  _hb_names=$AIONAS_HEALTH_COMPONENTS
  for _hb_f in "$(_aionas_h_dir)"/component.*; do
    [ -f "$_hb_f" ] || continue
    _hb_c=${_hb_f##*/component.}
    _aionas_h_token "$_hb_c" || continue
    case " $_hb_names " in *" $_hb_c "*) continue ;; esac
    _hb_names="$_hb_names $_hb_c"
  done
  for _hb_c in $_hb_names; do
    [ $_hb_n -lt 32 ] || break
    _hb_n=$((_hb_n + 1))
    printf '%s"%s":%s' "$_hb_sep" "$_hb_c" "$(_aionas_h_component "$_hb_c")"
    _hb_sep=,
  done
  printf '}'
  # scripts: {manifest name: installed version}
  printf ',"scripts":{'
  _hb_sep=""
  for _hb_c in $_hb_names; do
    _aionas_h_is_script "$_hb_c" || continue
    printf '%s"%s":%s' "$_hb_sep" "$_hb_c" "$(_aionas_h_str_or_null "$(_aionas_h_field "component.$_hb_c" 2)" _aionas_h_version)"
    _hb_sep=,
  done
  printf '}'
  # settings
  _hb_s=$(_aionas_h_field settings 1)
  case "$_hb_s" in in_sync | drifted | unknown) ;; *) _hb_s=unknown ;; esac
  printf ',"settings":{"state":"%s","drift_keys":%s}' "$_hb_s" "$(_aionas_h_items "$(_aionas_h_field settings 5)")"
  # last_sent
  printf ',"last_sent":{'
  _hb_sep=""
  for _hb_k in $AIONAS_HEALTH_SENT_KINDS; do
    printf '%s"%s":%s' "$_hb_sep" "$_hb_k" "$(_aionas_h_last_sent "$_hb_k")"
    _hb_sep=,
  done
  printf '}'
  # usage_probe
  _hb_c=$(_aionas_h_field usage_probe 1)
  { [ -n "$_hb_c" ] && _aionas_h_token "$_hb_c"; } || _hb_c=unknown
  printf ',"usage_probe":{"code":"%s","at":%s}' "$_hb_c" "$(_aionas_h_time "$(_aionas_h_field usage_probe 3)")"
  # rollout: off_by_rollout whenever the switch is off now
  printf ',"rollout":{'
  _hb_sep=""
  for _hb_k in $AIONAS_ROLLOUT_SWITCHES; do
    _hb_items=$(_aionas_h_items "$(_aionas_h_field "rollout.$_hb_k" 5)")
    _hb_code=null
    if aionas_policy_rollout_on "$_hb_k"; then
      _hb_s=$(_aionas_h_field "rollout.$_hb_k" 1)
      case "$_hb_s" in
        failed) _hb_code=$(_aionas_h_str_or_null "$(_aionas_h_field "rollout.$_hb_k" 4)" _aionas_h_token) ;;
        *) _hb_s=on ;;
      esac
    else
      _hb_s=off_by_rollout
    fi
    printf '%s"%s":{"state":"%s","code":%s,"items":%s}' "$_hb_sep" "$_hb_k" "$_hb_s" "$_hb_code" "$_hb_items"
    _hb_sep=,
  done
  printf '}'
  # update: the button's self-check, autoUpdate, the marketplace ref
  _hb_sc=$(aionas_claude_selfcheck)
  # shellcheck disable=SC2046 # two words: autoUpdate JSON, ref JSON
  set -- $(_aionas_h_marketplace)
  if [ "$_hb_sc" = ok ]; then
    printf ',"update":{"button":"ok","button_code":null,"auto_update":%s,"marketplace_ref":%s}' "$1" "$2"
  else
    printf ',"update":{"button":"unavailable","button_code":"%s","auto_update":%s,"marketplace_ref":%s}' "${_hb_sc#unavailable:}" "$1" "$2"
  fi
  printf '}\n'
}

# aionas_health_check FILE: exit 0 when FILE is a body the gateway's G3
# vocabulary accepts (see the top), 1 when it must not leave the computer.
aionas_health_check() {
  [ -f "$1" ] || return 1
  [ "$(wc -c <"$1" | tr -d ' ')" -le 8192 ] || return 1
  aionas_json_flatten "$1" 2>/dev/null | LC_ALL=C awk -F '\t' '
    BEGIN {
      split("schema reported_at plugin_version claude_code_version components scripts settings last_sent usage_probe rollout update", k, " ")
      for (i in k) top[k[i]] = 1
      ok = 1
    }
    {
      p = $1; t = $2; v = $3; n = split(p, s, ".")
      if (p == "") { if (t != "o") ok = 0; next }
      if (!(s[1] in top)) ok = 0
      if (s[1] == "components" && t == "o" && n >= 2) nc++
      if (s[1] == "settings" && s[2] == "drift_keys" && n == 3) nd++
      if (s[1] == "rollout" && s[3] == "items" && n == 4) ni[s[2]]++
      if (t == "s") {
        if (v ~ /^[a-z][a-z0-9_.-]{0,47}$/) next
        if (v ~ /^v?[0-9]+(\.[0-9]+)+([-+][A-Za-z0-9.-]+)?$/ && length(v) <= 64) next
        if (v ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/) next
        if (v ~ /^[A-Za-z0-9_.:-]+$/ && length(v) <= 64) next
        ok = 0
      }
      # keys too: a path segment is a token or an item name
      for (i = 1; i <= n; i++) if (s[i] !~ /^[A-Za-z0-9_.:-]+$/ || length(s[i]) > 64) ok = 0
    }
    END {
      if (nc > 32 || nd > 16) ok = 0
      for (x in ni) if (ni[x] > 16) ok = 0
      exit ok ? 0 : 1
    }'
}

# aionas_health_report: build, check and send the report when it is due (see
# the top). Exit 0 sent, 1 not sent (not due, no capability, refused, failed).
aionas_health_report() {
  aionas_enroll_has_alias || return 1
  aionas_policy_has_capability health_report || return 1
  _hr_d=$(aionas_savings_dir)
  aionas_mkdir "$_hr_d" || return 1
  aionas_lock_try health-report 60 || return 1
  _hr_b=$(mktemp "$_hr_d/.health.body.XXXXXX" 2>/dev/null) || { aionas_lock_release health-report; return 1; }
  _hr_o="$_hr_b.out"
  aionas_health_build >"$_hr_b"
  if ! aionas_health_check "$_hr_b"; then
    aionas_local_count health_dropped
    rm -f "$_hr_b"; aionas_lock_release health-report; return 1
  fi
  _hr_now=$(aionas_now)
  _hr_day=$(aionas_day_utc "$_hr_now")
  _hr_hash=$(sed 's/"reported_at":"[^"]*"//' "$_hr_b" | cksum | tr ' ' '-')
  _hr_last=$(sed -n '1p' "$_hr_d/health.last" 2>/dev/null)
  _hr_lday=$(printf '%s' "$_hr_last" | cut -f1)
  _hr_lhash=$(printf '%s' "$_hr_last" | cut -f2)
  _hr_lt=$(printf '%s' "$_hr_last" | cut -f3)
  aionas_is_uint "${_hr_lt:-x}" || _hr_lt=0
  _hr_due=""
  if [ "$_hr_lday" != "$_hr_day" ]; then
    _hr_due=1
  elif [ "$_hr_lhash" != "$_hr_hash" ] && [ $((_hr_now - _hr_lt)) -ge 600 ]; then
    _hr_due=1
  fi
  if [ -z "$_hr_due" ]; then rm -f "$_hr_b"; aionas_lock_release health-report; return 1; fi
  _hr_code=$(aionas_http POST /enroll/v1/health "$_hr_b" "$_hr_o")
  _hr_rc=$?
  rm -f "$_hr_b" "$_hr_o"
  case "$_hr_code" in
    2??) ;;
    400 | 413 | 429) aionas_local_count "health_rejected_$_hr_code" ;;
    *) aionas_lock_release health-report; return 1 ;;
  esac
  # Sent, or refused for its shape / the flood guard: not again until due.
  printf '%s\t%s\t%s\n' "$_hr_day" "$_hr_hash" "$_hr_now" | aionas_write_atomic "$_hr_d/health.last"
  aionas_lock_release health-report
  [ $_hr_rc -eq 0 ]
}
