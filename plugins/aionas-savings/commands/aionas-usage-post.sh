#!/usr/bin/env bash
# aionas-savings command: send one Claude Code rate-limit window the mod read
# from the engine to this organization's gateway (wave 34, AIO-1134, lane P1c).
# The mod (hooks/usage.tsx) runs it by argument vector, no shell:
#
#   aionas-usage-post.sh KIND PERCENT RESETS_AT
#       KIND       seven_day (sent as weekly_all, 10080 minutes) or five_hour
#                  (300 minutes)
#       PERCENT    whole percent used, 0 to 100
#       RESETS_AT  when the window resets, epoch seconds
#
# Prints ONE word and exits 0: posted | unchanged | throttled | skipped_<why>
# (skipped_no_capability, skipped_no_ids, skipped_busy, skipped_not_enrolled).
# Exit 1: the gateway did not accept it (nothing is recorded, the mod tries
# again later). Exit 2: a usage error.
#
# POST /cc-quota/v1/samples, the tool-keyed body (the same route and alias as
# the plan report and the usage probe), source "mod":
#   {"tool":"claude_code","source":"mod","observed_at","account_uuid",
#    "organization_uuid"[,"organization_name"][,"collector_version"],
#    "windows":[{"kind","window_minutes","used_percent","resets_at"}]}
# A reply 200 with "stored":0 (the same figure again) is a success.
#
# Sent only when the gateway's last good policy lists plugin_rollout (the
# proxy for a gateway that knows source "mod", W34-14): an older gateway
# would store it as plan_usage with no dedupe, so nothing is sent there and
# the /usage probe stays the fallback. Both ids come from ~/.claude.json
# (lib/claude-account.sh), never from Desktop environment variables; without
# them nothing is sent and a local count (usage_post_no_ids) is kept.
#
# The throttle is kept here too, from savings/usage/mod.last, because several
# sessions run at once: weekly at most every 10 minutes and only when the whole
# percent (or the reset) changed; five-hour at once when it crosses
# 50/80/90/100 or its reset changes, else once its last post is 10 minutes old
# (AIO-1259). mod.last holds one TAB line per window:
#   epoch<TAB>kind<TAB>pct<TAB>reset<TAB>seen
# (epoch = last post, seen = last time the mod confirmed the same figure).
# Numbers and kind names only: no prompt, reply, path or command text.
set -u
. "$(dirname "$0")/../lib/aionas.sh" || exit 1

kind_in=${1:-}
pct=${2:-}
reset=${3:-}
case "$kind_in" in
  seven_day) wire=weekly_all minutes=10080 ;;
  five_hour) wire=five_hour minutes=300 ;;
  *) echo "usage: aionas-usage-post.sh seven_day|five_hour PERCENT RESETS_AT" >&2; exit 2 ;;
esac
aionas_is_uint "$pct" && [ "$pct" -le 100 ] || exit 2
aionas_is_uint "$reset" && [ "$reset" -gt 0 ] || exit 2

# A local display fact, kept whatever the gateway can take (an older gateway,
# a policy not yet refreshed): the band reads it (aionas_band_usage5h). Only
# the POST below is gated. Whole percent and reset time, "<pct>|<reset>|<at>".
if [ "$kind_in" = five_hour ] && aionas_enroll_has_alias; then
  _ld="$(aionas_savings_dir)/usage"
  if aionas_mkdir "$_ld"; then
    printf '%s|%s|%s\n' "$pct" "$reset" "$(aionas_now)" | aionas_write_atomic "$_ld/mod5h.last" 2>/dev/null
  fi
fi

aionas_enroll_has_alias || { echo skipped_not_enrolled; exit 0; }
aionas_enroll_gateway >/dev/null 2>&1 || { echo skipped_not_enrolled; exit 0; }
aionas_policy_has_capability plugin_rollout || { echo skipped_no_capability; exit 0; }

. "$AIONAS_LIB/claude-account.sh" 2>/dev/null || exit 1
cj="${CLAUDE_CONFIG_DIR:-$(aionas_home)}/.claude.json"
acct="" org="" orgname=""
if [ -f "$cj" ]; then
  flat=$(aionas_json_flatten "$cj" 2>/dev/null) || flat=""
  fields=$(printf '%s\n' "$flat" | awk -F '\t' '
    $1 == "oauthAccount.billingType" { bt = $3 }
    $1 == "oauthAccount.accountUuid" { u = $3 }
    $1 == "oauthAccount.organizationUuid" && $2 == "s" { ou = $3 }
    END { printf "%s\037%s\037%s\n", bt, u, ou }')
  IFS="$(printf '\037')" read -r bt acct org <<FIELDS
$fields
FIELDS
  case "$bt" in api | none) echo skipped_no_ids; exit 0 ;; esac
  acct=$(_pr_uuid "$acct")
  org=$(_pr_uuid "$org")
  orgname=$(printf '%s\n' "$flat" | awk -F '\t' '$1 == "oauthAccount.organizationName" && $2 == "s" { print $3; exit }' | _pr_clean_name)
fi
if [ -z "$acct" ] || [ -z "$org" ]; then
  aionas_local_count usage_post_no_ids
  echo skipped_no_ids
  exit 0
fi

dir=$(aionas_savings_dir)
udir="$dir/usage"
aionas_mkdir "$udir" || exit 1
last="$udir/mod.last"
now=$(aionas_now)

aionas_lock_try usage-post 30 || { echo skipped_busy; exit 0; }
trap 'aionas_lock_release usage-post' EXIT

# This window's previous line (epoch pct reset seen), and the other window's
# line, kept as it is.
prev=$(awk -F '\t' -v k="$wire" '$2 == k { print $1 "\t" $3 "\t" $4 "\t" $5; exit }' "$last" 2>/dev/null)
others=$(awk -F '\t' -v k="$wire" '$2 != k && NF >= 4' "$last" 2>/dev/null)
p_epoch="" p_pct="" p_reset="" p_seen=""
if [ -n "$prev" ]; then
  IFS="$(printf '\t')" read -r p_epoch p_pct p_reset p_seen <<PREV
$prev
PREV
fi
if ! { aionas_is_uint "${p_epoch:-x}" && aionas_is_uint "${p_pct:-x}" && aionas_is_uint "${p_reset:-x}"; }; then
  p_epoch="" p_pct="" p_reset=""
fi

# band N of a five-hour percent: 0 <50, 1 50-79, 2 80-89, 3 90-99, 4 100.
band() { if [ "$1" -ge 100 ]; then echo 4; elif [ "$1" -ge 90 ]; then echo 3; elif [ "$1" -ge 80 ]; then echo 2; elif [ "$1" -ge 50 ]; then echo 1; else echo 0; fi; }
# differs A B: more than 60 s apart (the engine's reset time may jitter).
differs() { _d=$(($1 - $2)); [ "$_d" -gt 60 ] || [ "$_d" -lt -60 ]; }

# write_last EPOCH PCT RESET SEEN: replace this window's line.
write_last() {
  {
    [ -n "$others" ] && printf '%s\n' "$others"
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$wire" "$2" "$3" "$4"
  } | aionas_write_atomic "$last"
}

verdict=post
if [ -n "$p_epoch" ]; then
  if [ "$wire" = weekly_all ]; then
    if [ "$pct" = "$p_pct" ] && ! differs "$reset" "$p_reset"; then
      verdict=unchanged
    elif [ $((now - p_epoch)) -ge 0 ] && [ $((now - p_epoch)) -lt 600 ]; then
      verdict=throttled
    fi
  else
    if [ "$(band "$pct")" = "$(band "$p_pct")" ] && ! differs "$reset" "$p_reset" &&
      [ $((now - p_epoch)) -ge 0 ] && [ $((now - p_epoch)) -lt 600 ]; then verdict=unchanged; fi
  fi
fi
case "$verdict" in
  unchanged) write_last "$p_epoch" "$p_pct" "$p_reset" "$now"; echo unchanged; exit 0 ;;
  throttled) echo throttled; exit 0 ;;
esac

observed=$(date -u -r "$now" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$now" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)
resets_iso=$(date -u -r "$reset" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$reset" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)
[ -n "$observed" ] && [ -n "$resets_iso" ] || exit 1
who=",\"account_uuid\":\"$acct\",\"organization_uuid\":\"$org\""
[ -n "$orgname" ] && who="$who,\"organization_name\":\"$orgname\""
ver=$(aionas_plugin_version 2>/dev/null)
case "$ver" in '' | *[!0-9A-Za-z.+-]*) ;; *) who="$who,\"collector_version\":\"$ver\"" ;; esac
body="$udir/.post.$$"
out="$udir/.post.out.$$"
printf '{"tool":"claude_code","source":"mod","observed_at":"%s"%s,"windows":[{"kind":"%s","window_minutes":%s,"used_percent":%s,"resets_at":"%s"}]}' \
  "$observed" "$who" "$wire" "$minutes" "$pct" "$resets_iso" >"$body"
if aionas_http POST /cc-quota/v1/samples "$body" "$out" >/dev/null 2>&1; then
  write_last "$now" "$pct" "$reset" "$now"
  rm -f "$body" "$out"
  echo posted
  exit 0
fi
rm -f "$body" "$out"
exit 1
