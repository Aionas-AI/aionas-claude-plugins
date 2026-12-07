#!/usr/bin/env bash
# aionas-savings command: "Send a note to support" from the side panel
# (AIO-1150, W34-10, W34-12). The mod (hooks/panel.tsx) runs it by argument
# vector (no shell), with AIONAS_SESSION_ID set; the note itself comes in the
# environment (AIONAS_SUPPORT_NOTE), never on the command line, and is never
# written anywhere but the request body (a private temporary file removed
# right after the call) and never logged.
#
#   aionas-support-note.sh preview SURFACE PLAN_ROUTE BAND_STATE CHAT_TOKENS
#       prints the metadata object that goes with a note, on one line: the
#       panel shows exactly this list (and the person, organization, role and
#       computer the gateway adds from the enrollment)
#   aionas-support-note.sh send SURFACE PLAN_ROUTE BAND_STATE CHAT_TOKENS
#       POST /enroll/v1/support/issues {"note","metadata"} and prints one line:
#         sent <reference|->         201 (exit 0)
#         error <http status|000>    anything else (exit 1); the panel keeps the draft
#         unavailable                the gateway does not list support_note (exit 3, no call)
#         invalid                    an empty note or one over 1000 characters (exit 2)
#
# SURFACE cli|desktop|ide|unknown; PLAN_ROUTE and BAND_STATE lower-case tokens
# (anything else is sent as null); CHAT_TOKENS the chat's size, a positive
# integer (0 or anything else: null, never 0 - F10).
#
# Metadata only (W34-10): versions, surface, plan/route, each method's state,
# band state, chat size, saving, policy sync time, pending update, time sent.
# No hardware field, no chat content, no path, no key or alias value. The
# gateway sets the severity (medium) and the label from-plugin; the plugin
# sends neither.
set -u
. "$(dirname "$0")/../lib/aionas.sh" || exit 1
. "$(dirname "$0")/aionas-bypass-lib.sh" || exit 1

AIONAS_NOTE_MAX_CHARS=1000
AIONAS_NOTE_MAX_BYTES=8192
SID=${AIONAS_SESSION_ID:-}
_aionas_sid_ok "$SID" || SID=""

_sn_json_version() {
  if printf '%s\n' "${1:-}" | LC_ALL=C grep -Eq '^v?[0-9]+(\.[0-9]+){1,3}([-+][A-Za-z0-9.-]{1,24})?$'; then
    printf '"%s"' "$1"
  else
    printf 'null'
  fi
}

_sn_json_token() {
  if printf '%s\n' "${1:-}" | LC_ALL=C grep -Eq '^[a-z][a-z0-9_]{0,31}$'; then printf '"%s"' "$1"; else printf 'null'; fi
}

# aionas_support_metadata SURFACE PLAN_ROUTE BAND_STATE CHAT_TOKENS
aionas_support_metadata() {
  _sm_dir=$(aionas_savings_dir)
  _sm_plugin=$(aionas_plugin_version)
  case "${1:-}" in cli | desktop | ide | unknown) _sm_surface=$1 ;; *) _sm_surface=unknown ;; esac
  _sm_chat=null
  if aionas_is_uint "${4:-}" && [ "$4" -gt 0 ]; then _sm_chat=$((10#$4)); fi
  # Each band method's state: on | off | bypassed | released.
  _sm_methods=$(aionas_band_methods "$SID" 2>/dev/null | awk -F '\t' '
    $1 == "method" && NF == 9 && $2 ~ /^[a-z][a-z0-9_]*$/ && n < 16 {
      s = ($6 == 1) ? "released" : ($3 == "off") ? "off" : ($4 == 0) ? "bypassed" : "on"
      out = out (n++ ? "," : "") "\"" $2 "\":\"" s "\""
    }
    END { printf "{%s}", out }')
  # The saving since the start, in tokens (the policy answer's savings block);
  # a negative or missing figure is null.
  _sm_saving=$(aionas_band_policy "$_sm_dir/policy.json" 2>/dev/null | awk -F '\t' '
    $1 == "savings" && $6 ~ /^[0-9]+$/ && length($6) <= 15 { v = $6 }
    END { print (v == "") ? "null" : v + 0 }')
  _sm_synced=null
  _sm_f=$(awk -F '\t' '$1 == "F" && $2 ~ /^[0-9]+$/ { print $2; exit }' "$_sm_dir/policy.cache" 2>/dev/null)
  if aionas_is_uint "${_sm_f:-x}" && [ "$_sm_f" -gt 0 ]; then _sm_synced="\"$(aionas_iso_utc "$_sm_f")\""; fi
  _sm_up=$(sed -n '1p' "$_sm_dir/update/latest" 2>/dev/null)
  [ "$_sm_up" = "$_sm_plugin" ] && _sm_up=""
  printf '{"plugin_version":%s,"claude_code_version":%s,"surface":"%s","plan_route":%s,"methods":%s,"band_state":%s,"chat_tokens":%s,"saving_tokens":%s,"policy_synced_at":%s,"pending_update":%s,"sent_at":"%s"}\n' \
    "$(_sn_json_version "$_sm_plugin")" \
    "$(_sn_json_version "$(sed -n '1p' "$_sm_dir/update/claude_version" 2>/dev/null)")" \
    "$_sm_surface" "$(_sn_json_token "${2:-}")" "$_sm_methods" "$(_sn_json_token "${3:-}")" \
    "$_sm_chat" "$_sm_saving" "$_sm_synced" "$(_sn_json_version "$_sm_up")" "$(aionas_iso_utc "$(aionas_now)")"
}

# aionas_note_ok NOTE: exit 0 for 1..1000 characters with at least one that
# is not a space.
aionas_note_ok() {
  case "${1:-}" in *[![:space:]]*) ;; *) return 1 ;; esac
  _no_n=$(printf '%s' "$1" | LC_ALL=C awk 'BEGIN { RS = "\001" } { n += gsub(/[^\200-\277]/, "") } END { print n + 0 }')
  [ "$_no_n" -ge 1 ] && [ "$_no_n" -le "$AIONAS_NOTE_MAX_CHARS" ]
}

[ $# -eq 5 ] || { echo "Usage: aionas-support-note.sh preview|send SURFACE PLAN_ROUTE BAND_STATE CHAT_TOKENS"; exit 2; }
mode=$1
shift
case "$mode" in
  preview)
    aionas_enroll_has_alias || exit 0
    aionas_support_metadata "$@"
    exit 0
    ;;
  send) ;;
  *) echo "Usage: aionas-support-note.sh preview|send SURFACE PLAN_ROUTE BAND_STATE CHAT_TOKENS"; exit 2 ;;
esac

aionas_enroll_has_alias || { echo unavailable; exit 3; }
aionas_policy_has_capability support_note || { echo unavailable; exit 3; }
note=${AIONAS_SUPPORT_NOTE:-}
unset AIONAS_SUPPORT_NOTE
aionas_note_ok "$note" || { echo invalid; exit 2; }

dir=$(aionas_savings_dir)
aionas_mkdir "$dir" || { printf 'error\t000\n'; exit 1; }
body=$(umask 077 && mktemp "$dir/.support.body.XXXXXX" 2>/dev/null) || { printf 'error\t000\n'; exit 1; }
resp=$(umask 077 && mktemp "$dir/.support.resp.XXXXXX" 2>/dev/null) || { rm -f "$body"; printf 'error\t000\n'; exit 1; }
{
  printf '{"note":'
  aionas_json_escape "$note"
  printf ',"metadata":'
  aionas_support_metadata "$@" | tr -d '\n'
  printf '}'
} >"$body"
note=""
size=$(wc -c <"$body" | tr -d ' ')
if ! aionas_is_uint "$size" || [ "$size" -gt "$AIONAS_NOTE_MAX_BYTES" ]; then
  rm -f "$body" "$resp"
  echo invalid
  exit 2
fi
code=$(aionas_http POST /enroll/v1/support/issues "$body" "$resp")
rc=$?
rm -f "$body"
if [ $rc -eq 0 ] && [ "$code" = 201 ]; then
  ref=$(aionas_json_flatten "$resp" 2>/dev/null | awk -F '\t' '$1 == "reference" && ($2 == "s" || $2 == "n") && $3 ~ /^[A-Za-z0-9_-]+$/ && length($3) <= 32 { print $3; exit }')
  rm -f "$resp"
  printf 'sent\t%s\n' "${ref:--}"
  exit 0
fi
rm -f "$resp"
printf 'error\t%s\n' "$code"
exit 1
