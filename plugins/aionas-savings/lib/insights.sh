# aionas-savings: the person's recommendations from the gateway (AIO-1147
# plugin half, W34-5, W34-12). Source after lib/aionas.sh and
# lib/insights-cooldown.sh.
#
#   GET /enroll/v1/savings/insights?lang=<en|he>&tz=<minutes east of UTC>&suppress=<ids>
#
# - Called only when the gateway's last good policy lists the capability
#   savings_insights (an older gateway never sees the call, so it can never
#   answer 400 or 404 to it), at most once an hour (per attempt, so a failing
#   gateway is not asked more often), one try in the 3 s / 5 s limits.
# - The answer is cached as it came (savings/insights.json) after a check:
#   valid JSON, at most 64 KB, "schema": 1, "recommendations" an array. The
#   panel reads that cache while it draws, never the network. Unknown fields
#   are kept and ignored by the panel. A failed or refused answer keeps the
#   last good cache (no partial data is ever written).
# - The text in a card is the server's fixed template (W34-5): the plugin
#   writes no recommendation text and makes no model call for it.
# - tz is computed at each fetch from this computer's clock and is not kept;
#   suppress= comes from lib/insights-cooldown.sh (ids only).
# - Nothing about the person goes in the request but the alias header that
#   every enrolled call carries.
#
# Files under $(aionas_savings_dir):
#   insights.json    the last good answer
#   insights.meta    "<fetched epoch><TAB><lang>" of that answer
#   insights.status  "<epoch> <http status>" of the last attempt
#   insights.lang    the panel's language (en | he), written by the panel
AIONAS_INSIGHTS_INTERVAL=${AIONAS_INSIGHTS_INTERVAL:-3600}
AIONAS_INSIGHTS_MAX_BYTES=65536

# aionas_insights_lang: the panel's language, en (default) or he.
aionas_insights_lang() {
  _il=$(sed -n '1p' "$(aionas_savings_dir)/insights.lang" 2>/dev/null)
  case "$_il" in he) echo he ;; *) echo en ;; esac
}

# aionas_insights_set_lang en|he: remember the panel's language. Exit 2 for
# anything else.
aionas_insights_set_lang() {
  case "${1:-}" in en | he) ;; *) return 2 ;; esac
  aionas_mkdir "$(aionas_savings_dir)" || return 1
  printf '%s\n' "$1" | aionas_write_atomic "$(aionas_savings_dir)/insights.lang"
}

# aionas_insights_tz: this computer's UTC offset in whole minutes east of UTC
# (+0200 -> 120, -0500 -> -300), within -720..840; prints nothing (exit 1)
# when the clock gives no usable offset (the gateway then leaves out the
# time-band card, never guesses).
aionas_insights_tz() {
  _itz=$(${AIONAS_DATE:-date} +%z 2>/dev/null)
  case "$_itz" in [+-][0-9][0-9][0-9][0-9]) ;; *) return 1 ;; esac
  _itz_m=$(awk -v z="$_itz" 'BEGIN { s = (substr(z, 1, 1) == "-") ? -1 : 1; m = substr(z, 4, 2) + 0; if (m > 59) exit 1; print s * (substr(z, 2, 2) * 60 + m) }' </dev/null) || return 1
  [ -n "$_itz_m" ] || return 1
  [ "$_itz_m" -ge -720 ] && [ "$_itz_m" -le 840 ] || return 1
  echo "$_itz_m"
}

# aionas_insights_query: the query string of one fetch (no leading "?"):
# lang, then tz when known, then suppress when any id is held back.
aionas_insights_query() {
  _iq="lang=$(aionas_insights_lang)"
  _iq_tz=$(aionas_insights_tz) && _iq="$_iq&tz=$_iq_tz"
  _iq_s=$(aionas_insight_suppressed)
  [ -n "$_iq_s" ] && _iq="$_iq&suppress=$_iq_s"
  echo "$_iq"
}

# aionas_insights_valid FILE: exit 0 when FILE is an answer the panel may
# draw from (see the header).
aionas_insights_valid() {
  [ -f "$1" ] || return 1
  _iv_n=$(wc -c <"$1" 2>/dev/null | tr -d ' ')
  aionas_is_uint "$_iv_n" || return 1
  [ "$_iv_n" -gt 0 ] && [ "$_iv_n" -le "$AIONAS_INSIGHTS_MAX_BYTES" ] || return 1
  aionas_json_flatten "$1" 2>/dev/null | awk -F '\t' '
    $1 == "schema" && $2 == "n" && $3 == "1" { s = 1 }
    $1 == "recommendations" && $2 == "a" { r = 1 }
    END { exit (s && r) ? 0 : 1 }'
}

# aionas_insights_due [force]: exit 0 when a fetch may run now: never tried,
# the last attempt is an hour old (or in the future: a wrong clock), or
# "force" and the cache is in another language than the panel's.
aionas_insights_due() {
  _id_dir=$(aionas_savings_dir)
  _id_now=$(aionas_now)
  if [ "${1:-}" = force ]; then
    _id_lang=$(awk -F '\t' 'NR == 1 { print $2 }' "$_id_dir/insights.meta" 2>/dev/null)
    [ "$_id_lang" != "$(aionas_insights_lang)" ] && return 0
  fi
  _id_last=$(awk 'NR == 1 { print $1 }' "$_id_dir/insights.status" 2>/dev/null)
  aionas_is_uint "${_id_last:-x}" || return 0
  [ "$_id_last" -gt "$_id_now" ] && return 0
  [ $((_id_now - _id_last)) -ge "$AIONAS_INSIGHTS_INTERVAL" ]
}

# aionas_insights_sync [force]: one fetch when due (see aionas_insights_due).
# Exit 0 on a new cache; 1 when it kept the old one (network, status, a body
# that failed the check); 3 not enrolled; 4 another sync runs; 5 the gateway
# does not list savings_insights (no call); 6 not due.
aionas_insights_sync() {
  aionas_enroll_has_alias || return 3
  aionas_policy_has_capability savings_insights || return 5
  aionas_insights_due "${1:-}" || return 6
  _is_dir=$(aionas_savings_dir)
  aionas_mkdir "$_is_dir" || return 1
  aionas_lock_try insights-sync 30 || return 4
  _is_q=$(aionas_insights_query)
  _is_lang=$(aionas_insights_lang)
  _is_resp="$_is_dir/.insights.resp.$$"
  _is_code=$(aionas_http GET "/enroll/v1/savings/insights?$_is_q" - "$_is_resp")
  _is_rc=$?
  printf '%s %s\n' "$(aionas_now)" "$_is_code" | aionas_write_atomic "$_is_dir/insights.status"
  if [ $_is_rc -eq 0 ] && [ "$_is_code" = 200 ] && aionas_insights_valid "$_is_resp" &&
    mv -f "$_is_resp" "$_is_dir/insights.json"; then
    printf '%s\t%s\n' "$(aionas_now)" "$_is_lang" | aionas_write_atomic "$_is_dir/insights.meta"
    aionas_lock_release insights-sync
    return 0
  fi
  rm -f "$_is_resp"
  aionas_lock_release insights-sync
  [ $_is_rc -eq 3 ] && return 3
  return 1
}

# aionas_insights_cached: print the cached answer on ONE line (JSON allows no
# raw line break inside a string, so dropping CR/LF changes no value) when the
# gateway still lists savings_insights and the cache passes the check; else
# nothing (exit 1): the panel then shows "No recommendations yet".
aionas_insights_cached() {
  aionas_enroll_has_alias || return 1
  aionas_policy_has_capability savings_insights || return 1
  _ic_f="$(aionas_savings_dir)/insights.json"
  aionas_insights_valid "$_ic_f" || return 1
  tr -d '\r\n' <"$_ic_f"
  echo
}
