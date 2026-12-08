#!/usr/bin/env bash
# aionas-savings command: the side panel's facts and bookkeeping (AIO-1150
# panel half, AIO-1147 plugin half, wave 34). The mod (hooks/panel.tsx) runs
# it by argument vector (no shell), with AIONAS_SESSION_ID set. Numbers,
# names, versions and the cached recommendations only: no network call here
# except "lang", which may fetch the recommendations in the new language.
#
#   aionas-panel.sh [facts]      what the panel draws, tab separated:
#       clock <now> <utc offset seconds>
#       plugin <version|->                 (plugin.json)
#       claude_code <version|->            (the update-button self-check)
#       me ... / savings ...               (as `aionas-bypass.sh --band`)
#       method ... / window ... / compact_at ... / handoff ...
#       synced <epoch of the last good policy fetch|0>
#       gateway_host <host|->              (the band's plan/route check)
#       lang <en|he>                       (the panel's language, kept here so
#                                           it outlives the session)
#       update <version a newer plugin is waiting at|->
#       cap <support_note|savings_insights|savings_prompts> <1|0>
#       prompt <section> <prompt_id> <version>
#                                          (AIO-1169: one per side-panel
#                                           section the gateway serves a prompt
#                                           for; ids and versions only, never
#                                           the text; only with a gateway that
#                                           lists savings_prompts)
#       suppress <ids held back, comma separated|->
#       whatsnew <item>                    (only when lib/changelog.sh gives
#                                           the items of this version)
#       insights <the cached answer on one line>
#                                          (only while savings_insights is
#                                           listed and the cache is valid)
#   aionas-panel.sh shown <id>...   a card was drawn (cooldown bookkeeping)
#   aionas-panel.sh dismiss <id>    the person hid a card (30 days)
#   aionas-panel.sh acted <id>      the person used a card's button (14 days)
#   aionas-panel.sh lang <en|he>    the panel's language; fetches the cards in
#                                   that language when the cache is in the other
#                                   (only while savings_insights is listed)
#
# Exit 0; 2 for a usage error. Prints nothing for the bookkeeping commands.
set -u
. "$(dirname "$0")/../lib/aionas.sh" || exit 1
. "$(dirname "$0")/aionas-bypass-lib.sh" || exit 1
. "$AIONAS_LIB/insights-cooldown.sh" || exit 1
. "$AIONAS_LIB/insights.sh" || exit 1

SID=${AIONAS_SESSION_ID:-}
_aionas_sid_ok "$SID" || SID=""

# _panel_version STRING: STRING when it is a version, else "-".
_panel_version() {
  if printf '%s\n' "${1:-}" | LC_ALL=C grep -Eq '^v?[0-9]+(\.[0-9]+){1,3}([-+][A-Za-z0-9.-]{1,24})?$'; then
    printf '%s\n' "$1"
  else
    echo -
  fi
}

panel_facts() {
  aionas_enroll_has_alias || return 0
  aionas_bypass_apply_ends "$SID" >/dev/null 2>&1
  _pf_dir=$(aionas_savings_dir)
  _pf_plugin=$(_panel_version "$(aionas_plugin_version)")
  printf 'clock\t%s\t%s\n' "$(aionas_now)" "$(aionas_band_tz_offset)"
  printf 'plugin\t%s\n' "$_pf_plugin"
  printf 'claude_code\t%s\n' "$(_panel_version "$(sed -n '1p' "$_pf_dir/update/claude_version" 2>/dev/null)")"
  aionas_band_policy "$_pf_dir/policy.json"
  aionas_band_methods "$SID"
  aionas_band_handoff "$SID"
  _pf_f=$(awk -F '\t' '$1 == "F" && $2 ~ /^[0-9]+$/ { print $2; exit }' "$_pf_dir/policy.cache" 2>/dev/null)
  printf 'synced\t%s\n' "${_pf_f:-0}"
  printf 'gateway_host\t%s\n' "$(aionas_band_gateway_host)"
  printf 'lang\t%s\n' "$(aionas_insights_lang)"
  printf 'seen\t%s\n' "$(aionas_whatsnew_seen)"
  # A newer plugin waiting (the update marker's file, lane P1a): a version
  # other than this one, else "-".
  _pf_up=$(_panel_version "$(sed -n '1p' "$_pf_dir/update/latest" 2>/dev/null)")
  [ "$_pf_up" = "$_pf_plugin" ] && _pf_up=-
  printf 'update\t%s\n' "$_pf_up"
  for _pf_c in support_note savings_insights savings_prompts; do
    if aionas_policy_has_capability "$_pf_c"; then printf 'cap\t%s\t1\n' "$_pf_c"; else printf 'cap\t%s\t0\n' "$_pf_c"; fi
  done
  aionas_policy_prompts 2>/dev/null | awk -F '\t' 'n < 16 { n++; print "prompt\t" $1 "\t" $2 "\t" $4 }'
  _pf_s=$(aionas_insight_suppressed)
  printf 'suppress\t%s\n' "${_pf_s:--}"
  # What's new (AIO-1150): the items of this version from the CHANGELOG, when
  # lane P1a's lib/changelog.sh is there (else the panel's one-line text).
  if [ "$_pf_plugin" != - ] && [ -f "$AIONAS_LIB/changelog.sh" ] && . "$AIONAS_LIB/changelog.sh" 2>/dev/null &&
    command -v aionas_changelog_items >/dev/null 2>&1; then
    aionas_changelog_items "$_pf_plugin" 2>/dev/null | LC_ALL=C awk '
      { gsub(/[\001-\037\177]/, " "); sub(/^ +/, ""); sub(/ +$/, "") }
      $0 != "" && n < 8 { n++; print "whatsnew\t" substr($0, 1, 400) }'
  fi
  _pf_i=$(aionas_insights_cached 2>/dev/null) && [ -n "$_pf_i" ] && printf 'insights\t%s\n' "$_pf_i"
  return 0
}

case "${1:-facts}" in
  facts)
    panel_facts
    exit 0
    ;;
  shown)
    shift
    for _id in "$@"; do aionas_insight_shown "$_id" >/dev/null 2>&1; done
    exit 0
    ;;
  dismiss)
    aionas_insight_id_ok "${2:-}" || exit 2
    aionas_insight_dismissed "$2" >/dev/null 2>&1
    exit 0
    ;;
  acted)
    aionas_insight_id_ok "${2:-}" || exit 2
    aionas_insight_acted "$2" >/dev/null 2>&1
    exit 0
    ;;
  seen)
    aionas_whatsnew_set_seen "${2:-}" || exit 2
    exit 0
    ;;
  lang)
    aionas_insights_set_lang "${2:-}" || exit 2
    aionas_insights_sync force >/dev/null 2>&1
    exit 0
    ;;
  *)
    echo "Usage: aionas-panel.sh [facts | shown <id>... | dismiss <id> | acted <id> | lang <en|he> | seen <version>]"
    exit 2
    ;;
esac
