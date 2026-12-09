# aionas-savings policy cache (AIO-855, W24-1/W24-2/W24-P2).
#
# Files under $(aionas_savings_dir):
#   policy.cache          the last good policy (see policy.awk for the format)
#   policy.json           the raw last good answer (numbers and names only)
#   sessions/<sid>.cache  the policy a session was started with (its pin)
#   local-overrides.tsv   bypasses made on this computer: method status from until
#   sync.status           "<epoch> <http status>" of the last sync attempt
#
# A session reads its pin, so a policy change applies from the next session
# only. With nothing cached every method is on (but AIONAS_DEFAULT_OFF_METHODS) and
# self-override and self-release are allowed (W24-1, W24-2). Required methods are always on and
# can never be overridden or released.

# aionas_policy_sync: fetch the person's policy in one try (3 s connect, 5 s
# total) and replace the cache only with a valid answer. Exit 0 on a new
# cache; 1 when it kept the old one (network, status, invalid body); 3 when
# the computer is not enrolled; 4 when another sync holds the lock.
aionas_policy_sync() {
  _ps_dir=$(aionas_savings_dir)
  aionas_mkdir "$_ps_dir" || return 1
  aionas_lock_try policy-sync 30 || return 4
  _ps_resp="$_ps_dir/.policy.resp.$$"
  _ps_code=$(aionas_http GET /enroll/v1/savings/policy - "$_ps_resp")
  _ps_rc=$?
  printf '%s %s\n' "$(aionas_now)" "$_ps_code" | aionas_write_atomic "$_ps_dir/sync.status"
  if [ $_ps_rc -eq 0 ] &&
    aionas_json_flatten "$_ps_resp" 2>/dev/null |
    awk -v now="$(aionas_now)" -v methods="$AIONAS_METHODS" -f "$AIONAS_LIB/time.awk" -f "$AIONAS_LIB/policy.awk" >"$_ps_dir/.policy.cache.$$" &&
    mv -f "$_ps_dir/.policy.cache.$$" "$_ps_dir/policy.cache"; then
    mv -f "$_ps_resp" "$_ps_dir/policy.json"
    aionas_lock_release policy-sync
    return 0
  fi
  rm -f "$_ps_resp" "$_ps_dir/.policy.cache.$$"
  aionas_lock_release policy-sync
  [ $_ps_rc -eq 3 ] && return 3
  return 1
}

# aionas_policy_pin SESSION_ID: pin the current cache to a session. An
# existing pin is kept (a resumed or compacted session keeps its policy).
# With nothing cached the pin says "defaults". At most 200 pins are kept.
aionas_policy_pin() {
  _aionas_sid_ok "$1" || return 2
  _pp_dir="$(aionas_savings_dir)/sessions"
  aionas_mkdir "$_pp_dir" || return 1
  [ -f "$_pp_dir/$1.cache" ] && return 0
  if [ -f "$(aionas_savings_dir)/policy.cache" ]; then
    aionas_write_atomic "$_pp_dir/$1.cache" <"$(aionas_savings_dir)/policy.cache" || return 1
  else
    printf 'V\t1\nD\tdefaults\n' | aionas_write_atomic "$_pp_dir/$1.cache" || return 1
  fi
  # shellcheck disable=SC2012
  ls -1t "$_pp_dir" 2>/dev/null | grep '\.cache$' | sed -n '201,$p' | while IFS= read -r _pp_old; do
    rm -f "$_pp_dir/$_pp_old"
  done
  return 0
}

# aionas_policy_state METHOD [SESSION_ID]: print on or off. Exit 2 for a
# method outside the catalog.
aionas_policy_state() {
  aionas_is_method "$1" || return 2
  # Not enrolled (no alias from the one install): every method is off, so a
  # copy of this public plugin installed by anyone else changes nothing.
  aionas_enroll_has_alias || { echo off; return 0; }
  if aionas_is_required "$1"; then echo on; return 0; fi
  _st_row=$(_aionas_policy_row "$1" "${2:-}")
  if [ -z "$_st_row" ]; then
    if aionas_is_default_off "$1"; then echo off; else echo on; fi
    return 0
  fi
  set -- $_st_row
  # M method state required self_override self_release released
  if [ "$3" = off ] || [ "$7" = 1 ]; then echo off; else echo on; fi
}

# aionas_policy_self_override_allowed METHOD [SESSION_ID]: exit 0 when the
# person may bypass the method without asking (default yes; required: no).
aionas_policy_self_override_allowed() {
  aionas_is_method "$1" || return 2
  aionas_is_required "$1" && return 1
  _so_row=$(_aionas_policy_row "$1" "${2:-}")
  [ -z "$_so_row" ] && return 0
  set -- $_so_row
  [ "$5" = 1 ]
}

# aionas_policy_self_release_allowed METHOD [SESSION_ID]: exit 0 when the
# person may release themself from the method (default yes; required: no).
aionas_policy_self_release_allowed() {
  aionas_is_method "$1" || return 2
  aionas_is_required "$1" && return 1
  _sr_row=$(_aionas_policy_row "$1" "${2:-}")
  [ -z "$_sr_row" ] && return 0
  set -- $_sr_row
  [ "$6" = 1 ]
}

# aionas_policy_param METHOD KEY [SESSION_ID]: print the raw value of a
# method parameter (nested keys joined with "."). Exit 1 when it is not set.
aionas_policy_param() {
  aionas_is_method "$1" || return 2
  _pa_f=$(_aionas_policy_file "${3:-}") || return 1
  awk -F '\t' -v m="$1" -v k="$2" '$1 == "P" && $2 == m && $3 == k { print $5; f = 1; exit } END { exit f ? 0 : 1 }' "$_pa_f"
}

# aionas_policy_bypassed METHOD [SESSION_ID]: exit 0 when an override is in
# force now: a self or approved override from the server (as pinned), or one
# made on this computer since (local-overrides.tsv). Required methods: never.
aionas_policy_bypassed() {
  aionas_is_method "$1" || return 2
  aionas_is_required "$1" && return 1
  _by_now=$(aionas_now)
  _by_f=$(_aionas_policy_file "${2:-}")
  _by_l="$(aionas_savings_dir)/local-overrides.tsv"
  if [ -n "$_by_f" ]; then
    awk -F '\t' -v m="$1" -v now="$_by_now" '
      $1 == "O" && $2 == m && ($3 == "self" || $3 == "approved") && $4 <= now && ($5 == 0 || $5 > now) { f = 1; exit }
      END { exit f ? 0 : 1 }' "$_by_f" && return 0
  fi
  [ -f "$_by_l" ] || return 1
  awk -F '\t' -v m="$1" -v now="$_by_now" '
    $1 == m && ($2 == "self" || $2 == "approved") && $3 <= now && $4 > now { f = 1; exit }
    END { exit f ? 0 : 1 }' "$_by_l"
}

# aionas_policy_active METHOD [SESSION_ID]: exit 0 when the method should act
# now (on, and not bypassed). Required methods are always active.
aionas_policy_active() {
  _ac_s=$(aionas_policy_state "$1" "${2:-}") || return 2
  [ "$_ac_s" = on ] || return 1
  aionas_policy_bypassed "$1" "${2:-}" && return 1
  return 0
}

# aionas_override_local_add METHOD SECONDS [STATUS]: record on this computer
# that METHOD is bypassed for SECONDS (1 s to 30 days) from now, so it takes
# effect at once, before the next policy sync. STATUS is self (default) or
# approved. Expired rows are dropped. Required methods are refused (exit 2).
aionas_override_local_add() {
  aionas_is_method "$1" || return 2
  aionas_is_required "$1" && return 2
  aionas_is_uint "$2" || return 2
  { [ "$2" -ge 1 ] && [ "$2" -le 2592000 ]; } || return 2
  case "${3:-self}" in self | approved) ;; *) return 2 ;; esac
  _lo_dir=$(aionas_savings_dir)
  aionas_mkdir "$_lo_dir" || return 1
  _lo_now=$(aionas_now)
  {
    [ -f "$_lo_dir/local-overrides.tsv" ] &&
      awk -F '\t' -v now="$_lo_now" '$4 > now' "$_lo_dir/local-overrides.tsv"
    printf '%s\t%s\t%s\t%s\n' "$1" "${3:-self}" "$_lo_now" $((_lo_now + $2))
  } | aionas_write_atomic "$_lo_dir/local-overrides.tsv"
}

# aionas_policy_has_capability NAME: exit 0 when the gateway's last good
# policy answer listed NAME in "capabilities" (AIO-1077: counters_client,
# requests_client, limit_guard). It reads the current cache, never a
# session's pin: it is about the gateway now. Nothing cached, or an older
# gateway that lists none: exit 1, and the plugin keeps the 0.6.1 wire.
aionas_policy_has_capability() {
  case "${1:-}" in '' | *[!a-z0-9_]*) return 2 ;; esac
  awk -F '\t' -v c="$1" '$1 == "C" && $2 == c { f = 1; exit } END { exit f ? 0 : 1 }' "$(aionas_savings_dir)/policy.cache" 2>/dev/null
}

# --- Savings prompts (AIO-1169, wave 34.1) ------------------------------------
# The gateway keeps every "how to act" prompt in its savings catalog; its
# policy answer lists only {prompt_id, version, section} (Q rows) and the
# capability savings_prompts, never the text. The plugin has no prompt of its
# own (Tal 2026-12-08): no gateway, no capability or no entry, no prompt.

# aionas_policy_prompts: print "<section> <prompt_id> <s|n> <version>" (tab
# separated) for each prompt the gateway serves this person now. Prints nothing
# (exit 1) when the computer is not enrolled, has no valid gateway, or the last
# good answer did not list savings_prompts. Reads the current cache, never a
# session's pin: it is about the gateway now.
aionas_policy_prompts() {
  aionas_enroll_has_alias || return 1
  aionas_enroll_gateway >/dev/null 2>&1 || return 1
  aionas_policy_has_capability savings_prompts || return 1
  awk -F '\t' '$1 == "Q" && NF == 5 { print $2 "\t" $3 "\t" $4 "\t" $5 }' "$(aionas_savings_dir)/policy.cache" 2>/dev/null
}

# aionas_policy_prompt PROMPT_ID: print "<s|n> <version>" (tab separated) of
# that prompt, from aionas_policy_prompts. Exit 1 when it is not served.
aionas_policy_prompt() {
  case "${1:-}" in '' | *[!a-z0-9_.-]*) return 2 ;; esac
  aionas_policy_prompts | awk -F '\t' -v id="$1" '$2 == id { print $3 "\t" $4; f = 1; exit } END { exit f ? 0 : 1 }'
}

# --- Rollout switches (AIO-1151, W34-14, W34-15) ------------------------------
# The four behaviors that change something on the computer. Each follows the
# gateway's answer for this person (W34-15: on by default for new organizations,
# off for organizations that existed at the upgrade, until turned on): the switch is ON
# only when ALL of these hold, else it is off (fail closed):
#   - the computer is enrolled (a well-formed alias);
#   - the last good policy answer listed the capability plugin_rollout (an
#     older gateway lists none: every switch is off there);
#   - that answer had "rollout": {"<switch>": true} (an R <switch> 1 row);
#   - that answer is at most 48 hours old (a stale cache turns every switch
#     off: a switch turned off on the gateway stops at the next good fetch,
#     and a computer that cannot reach the gateway stops after 48 hours).
# It reads the CURRENT cache, never a session's pin, so a switch turned off
# applies from the next policy fetch (at most an hour), not the next session.
# Nothing else in the plugin reads "rollout" from policy.json.
AIONAS_ROLLOUT_SWITCHES="settings_fix leftover_cleanup cursor_wrapper_removal auto_update_off"
AIONAS_ROLLOUT_MAX_AGE=172800

# aionas_is_rollout_switch NAME: exit 0 for one of the four switch ids.
aionas_is_rollout_switch() {
  case " $AIONAS_ROLLOUT_SWITCHES " in *" ${1:-x} "*) return 0 ;; esac
  return 1
}

# aionas_policy_age: print the seconds since the last good policy fetch (the
# F row of policy.cache). Exit 1 (prints nothing) when nothing is cached or
# the row is malformed; a fetch time more than 5 minutes in the future is
# malformed too (a wrong clock must not keep a cache young forever).
aionas_policy_age() {
  _pg_f=$(awk -F '\t' '$1 == "F" { print $2; exit }' "$(aionas_savings_dir)/policy.cache" 2>/dev/null)
  aionas_is_uint "${_pg_f:-x}" || return 1
  _pg_now=$(aionas_now)
  [ "$_pg_f" -le $((_pg_now + 300)) ] || return 1
  if [ "$_pg_f" -gt "$_pg_now" ]; then echo 0; else echo $((_pg_now - _pg_f)); fi
}

# aionas_policy_rollout_on SWITCH: exit 0 when the switch is on for this
# person now (see above), 1 when it is off, 2 for a name outside the four.
aionas_policy_rollout_on() {
  aionas_is_rollout_switch "${1:-}" || return 2
  aionas_enroll_has_alias || return 1
  aionas_policy_has_capability plugin_rollout || return 1
  _ro_age=$(aionas_policy_age) || return 1
  [ "$_ro_age" -le "$AIONAS_ROLLOUT_MAX_AGE" ] || return 1
  awk -F '\t' -v s="$1" '$1 == "R" && $2 == s && NF == 3 { v = $3 } END { exit v == "1" ? 0 : 1 }' \
    "$(aionas_savings_dir)/policy.cache" 2>/dev/null
}

# --- internal -------------------------------------------------------------

_aionas_sid_ok() {
  case "$1" in '' | *[!A-Za-z0-9_-]*) return 1 ;; esac
  [ ${#1} -le 128 ]
}

# The file a lookup reads: the session's pin, else the last good cache.
# Prints nothing (exit 1) when neither exists: the defaults apply.
_aionas_policy_file() {
  if [ -n "$1" ] && _aionas_sid_ok "$1" && [ -f "$(aionas_savings_dir)/sessions/$1.cache" ]; then
    echo "$(aionas_savings_dir)/sessions/$1.cache"
  elif [ -f "$(aionas_savings_dir)/policy.cache" ]; then
    echo "$(aionas_savings_dir)/policy.cache"
  else
    return 1
  fi
}

_aionas_policy_row() {
  _pr_f=$(_aionas_policy_file "$2") || return 0
  awk -F '\t' -v m="$1" '$1 == "M" && $2 == m { print; exit }' "$_pr_f"
}
