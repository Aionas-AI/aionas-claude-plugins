#!/usr/bin/env bash
# aionas-savings command: an Optimize press in the side panel (AIO-1169, wave
# 34.1; AIO-1160 folded in). The mod (hooks/panel.tsx) runs it by argument
# vector (no shell). It asks the gateway for one savings prompt and records the
# use in the same request:
#
#   aionas-prompt-use.sh PROMPT_ID SURFACE EVENT_UID
#       POST /enroll/v1/savings/prompts/<PROMPT_ID>/use with exactly
#       {"event_uid","version","surface","plugin_version"} and prints:
#         ok                  then the gateway's answer {prompt_id, version,
#                             text, recorded} on the next line (exit 0, 200)
#         error <status|000>  anything else, or an answer without the text
#                             (exit 1): the panel shows a short error and
#                             opens nothing
#         unavailable         no call made (exit 3): not enrolled, no gateway,
#                             the gateway does not list savings_prompts, or
#                             PROMPT_ID is not in its policy answer
#         invalid             a bad argument (exit 2)
#
# SURFACE desktop|terminal. EVENT_UID is made on the computer by the panel
# (a retry of the same press sends the same one, so the gateway counts it
# once). The version is the one the policy answer listed. Nothing else is
# sent: no folder, file, chat, prompt or transcript. The plugin holds no prompt
# text of its own; the text comes only from this answer and is never written
# anywhere but the response file, removed right after it is printed.
set -u
. "$(dirname "$0")/../lib/aionas.sh" || exit 1

AIONAS_PROMPT_MAX_BYTES=65536

[ $# -eq 3 ] || { echo invalid; exit 2; }
id=$1 surface=$2 uid=$3
case "$id" in '' | *[!a-z0-9_.-]* | [!a-z0-9]* | *..*) echo invalid; exit 2 ;; esac
[ ${#id} -le 64 ] || { echo invalid; exit 2; }
case "$surface" in desktop | terminal) ;; *) echo invalid; exit 2 ;; esac
case "$uid" in '' | *[!A-Za-z0-9_-]*) echo invalid; exit 2 ;; esac
{ [ ${#uid} -ge 8 ] && [ ${#uid} -le 64 ]; } || { echo invalid; exit 2; }

entry=$(aionas_policy_prompt "$id") || { echo unavailable; exit 3; }
vtype=${entry%%	*}
version=${entry#*	}
plugin=$(aionas_plugin_version)
if printf '%s\n' "$plugin" | LC_ALL=C grep -Eq '^[0-9]+(\.[0-9]+){1,3}([-+][A-Za-z0-9.-]{1,24})?$'; then
  plugin_json="\"$plugin\""
else
  plugin_json=null
fi
if [ "$vtype" = n ]; then version_json=$version; else version_json="\"$version\""; fi

dir=$(aionas_savings_dir)
aionas_mkdir "$dir" || { printf 'error\t000\n'; exit 1; }
body=$(umask 077 && mktemp "$dir/.prompt.body.XXXXXX" 2>/dev/null) || { printf 'error\t000\n'; exit 1; }
resp=$(umask 077 && mktemp "$dir/.prompt.resp.XXXXXX" 2>/dev/null) || { rm -f "$body"; printf 'error\t000\n'; exit 1; }
printf '{"event_uid":"%s","version":%s,"surface":"%s","plugin_version":%s}' \
  "$uid" "$version_json" "$surface" "$plugin_json" >"$body"
code=$(aionas_http POST "/enroll/v1/savings/prompts/$id/use" "$body" "$resp")
rc=$?
rm -f "$body"
if [ $rc -eq 3 ]; then rm -f "$resp"; echo unavailable; exit 3; fi
if [ $rc -ne 0 ] || [ "$code" != 200 ]; then
  rm -f "$resp"
  printf 'error\t%s\n' "$code"
  exit 1
fi
size=$(wc -c <"$resp" | tr -d ' ')
# The answer must name this prompt and carry a non-empty text.
if aionas_is_uint "$size" && [ "$size" -le "$AIONAS_PROMPT_MAX_BYTES" ] &&
  aionas_json_flatten "$resp" 2>/dev/null | awk -F '\t' -v id="$id" '
    $1 == "prompt_id" && $2 == "s" && $3 == id { p = 1 }
    $1 == "text" && $2 == "s" && $3 != "" { t = 1 }
    END { exit (p && t) ? 0 : 1 }'; then
  echo ok
  tr -d '\r\n' <"$resp"
  echo
  rm -f "$resp"
  exit 0
fi
rm -f "$resp"
printf 'error\t%s\n' "$code"
exit 1
