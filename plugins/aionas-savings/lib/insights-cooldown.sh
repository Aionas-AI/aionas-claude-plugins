# aionas-savings: the cooldowns of the personal recommendations (AIO-1147
# plugin half, W34-12). Source after lib/aionas.sh.
#
# The gateway keeps no per-person state for them (W34-12): "already shown"
# and "dismissed" are kept HERE, on the computer, and sent with the next
# fetch as suppress=<ids>; the server then skips those kinds and fills from
# the next ranked one. The "it worked" follow-up card is deferred to 0.8.x.
#
# File $(aionas_savings_dir)/insights-cooldown.tsv, one row per card id
# (the server's opaque `id`; ids only, never a title or a body):
#   <id> <cycle_start epoch|0> <shows> <dismissed epoch|0> <acted epoch|0>
#
# Rules (all the numbers are here, in one place):
#   - a card shows for AIONAS_INSIGHT_SHOW_SECONDS (1 day) from the first time
#     the panel drew it in a cycle; then it is held back until 7 days after
#     that start, and may come back at most AIONAS_INSIGHT_MAX_SHOWS (3) times
#     (the issue's "comes back after 7 days, at most 3 times");
#   - "hide" (dismissed): held back 30 days;
#   - acted on (its button): held back 14 days (the recheck; the "it worked"
#     card itself is 0.8.x).
AIONAS_INSIGHT_SHOW_SECONDS=86400
AIONAS_INSIGHT_RETURN_SECONDS=604800
AIONAS_INSIGHT_MAX_SHOWS=3
AIONAS_INSIGHT_DISMISS_SECONDS=2592000
AIONAS_INSIGHT_ACTED_SECONDS=1209600
# suppress= carries at most 13 ids (the gateway reads at most 13: one per kind)
AIONAS_INSIGHT_SUPPRESS_MAX=13
# rows kept in the file (oldest dropped first)
AIONAS_INSIGHT_ROWS_MAX=64

# aionas_insight_id_ok ID: exit 0 for a card id the plugin keeps (the
# gateway's kind ids are lower-case words; a later per-repo card may add a
# suffix after ":" or ".").
aionas_insight_id_ok() {
  case "${1:-}" in '' | *[!a-z0-9_.:-]*) return 1 ;; esac
  case "$1" in [a-z]*) ;; *) return 1 ;; esac
  [ ${#1} -le 64 ]
}

_aionas_icd_file() { echo "$(aionas_savings_dir)/insights-cooldown.tsv"; }

# _aionas_icd_update ID FIELD: rewrite the file with ID's row changed by one
# event (shown | dismissed | acted) at now; malformed rows are dropped.
_aionas_icd_update() {
  aionas_insight_id_ok "$1" || return 2
  _icd_dir=$(aionas_savings_dir)
  aionas_mkdir "$_icd_dir" || return 1
  _icd_f=$(_aionas_icd_file)
  {
    [ -f "$_icd_f" ] && cat "$_icd_f"
    :
  } | awk -F '\t' -v id="$1" -v ev="$2" -v now="$(aionas_now)" -v show="$AIONAS_INSIGHT_SHOW_SECONDS" \
    -v ret="$AIONAS_INSIGHT_RETURN_SECONDS" -v maxs="$AIONAS_INSIGHT_MAX_SHOWS" -v rows="$AIONAS_INSIGHT_ROWS_MAX" '
    function ok(r) { return r ~ /^[0-9]+$/ && length(r) <= 15 }
    NF == 5 && $1 ~ /^[a-z][a-z0-9_.:-]*$/ && length($1) <= 64 && ok($2) && ok($3) && ok($4) && ok($5) {
      if ($1 == id) { s = $2; n = $3; d = $4; a = $5; have = 1; next }
      keep[++k] = $0
    }
    END {
      if (!have) { s = 0; n = 0; d = 0; a = 0 }
      if (ev == "shown") {
        # a new cycle: never shown, or the last one is over (7 days) and the
        # card may still come back; else the running cycle stays as it is
        if (n == 0 || (now - s >= ret && n < maxs)) { s = now; n = n + 1 }
      } else if (ev == "dismissed") d = now
      else if (ev == "acted") a = now
      first = (k + 1 > rows) ? k + 2 - rows : 1
      for (i = first; i <= k; i++) print keep[i]
      printf "%s\t%d\t%d\t%d\t%d\n", id, s, n, d, a
    }' | aionas_write_atomic "$_icd_f"
}

# aionas_insight_shown ID / aionas_insight_dismissed ID / aionas_insight_acted ID
aionas_insight_shown() { _aionas_icd_update "${1:-}" shown; }
aionas_insight_dismissed() { _aionas_icd_update "${1:-}" dismissed; }
aionas_insight_acted() { _aionas_icd_update "${1:-}" acted; }

# aionas_insight_suppressed: print the ids held back now, comma separated
# (at most 13; nothing when none). A card inside its show day is NOT held
# back: it stays on the panel for that day.
aionas_insight_suppressed() {
  _isu_f=$(_aionas_icd_file)
  [ -f "$_isu_f" ] || return 0
  awk -F '\t' -v now="$(aionas_now)" -v show="$AIONAS_INSIGHT_SHOW_SECONDS" -v ret="$AIONAS_INSIGHT_RETURN_SECONDS" \
    -v maxs="$AIONAS_INSIGHT_MAX_SHOWS" -v dis="$AIONAS_INSIGHT_DISMISS_SECONDS" -v act="$AIONAS_INSIGHT_ACTED_SECONDS" \
    -v cap="$AIONAS_INSIGHT_SUPPRESS_MAX" '
    function ok(r) { return r ~ /^[0-9]+$/ && length(r) <= 15 }
    NF == 5 && $1 ~ /^[a-z][a-z0-9_.:-]*$/ && length($1) <= 64 && ok($2) && ok($3) && ok($4) && ok($5) {
      s = $2 + 0; n = $3 + 0; d = $4 + 0; a = $5 + 0; held = 0
      if (d > 0 && now - d < dis) held = 1
      else if (a > 0 && now - a < act) held = 1
      else if (n > 0 && now - s >= show) {
        # after its show day: held until the 7 days are over, and for good
        # once it came back the last allowed time
        if (now - s < ret || n >= maxs) held = 1
      }
      if (held && !($1 in seen) && c < cap) { seen[$1] = 1; out = out (c++ ? "," : "") $1 }
    }
    END { if (c) print out }' "$_isu_f"
}
