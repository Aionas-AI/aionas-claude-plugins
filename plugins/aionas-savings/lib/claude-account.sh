# aionas-savings helpers for the Claude login file's account fields (AIO‑901).
# Sourced by hooks/plan-report.sh and lib/usage-probe.sh so both send the same
# account and organization the same way. POSIX sh; also bash 3.2 and Git Bash.
# Nothing here touches the network or runs a program found on PATH other than
# awk.

# _pr_uuid VALUE: VALUE when it matches ^[0-9a-fA-F-]{8,64}$, else nothing.
_pr_uuid() {
  case "$1" in '' | *[!0-9a-fA-F-]*) return 0 ;; esac
  if [ ${#1} -ge 8 ] && [ ${#1} -le 64 ]; then printf '%s' "$1"; fi
  return 0
}

# _pr_clean_name: stdin is the raw JSON text of a string (escapes kept). Prints
# the same kind of text with the control characters (C0, DEL, C1) and the bidi
# characters (U+061C, U+200E/F, U+202A-202E, U+2066-2069) removed, whether they
# are written as UTF-8 or as \uXXXX / \n / \t ..., spaces trimmed at both ends
# and cut to 128 characters. Byte-wise (LC_ALL=C), so it is the same in every awk.
_pr_clean_name() {
  LC_ALL=C awk '
    BEGIN { for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i; max = 128 }
    function hex4(h,   i, c, v) {
      if (h !~ /^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/) return -1
      v = 0
      for (i = 1; i <= 4; i++) { c = index("0123456789abcdef", tolower(substr(h, i, 1))); v = v * 16 + c - 1 }
      return v
    }
    function bad(v) {
      return v < 32 || (v >= 127 && v <= 159) || v == 1564 || v == 8206 || v == 8207 ||
        (v >= 8234 && v <= 8238) || (v >= 8294 && v <= 8297)
    }
    function add(t) { tok[++nt] = t }
    { s = $0; n = length(s); i = 1
      while (i <= n) {
        c = substr(s, i, 1); b = ord[c] + 0
        if (c == "\\") {
          d = substr(s, i + 1, 1)
          if (d == "u") {
            v = hex4(substr(s, i + 2, 4))
            if (v < 0) { i += 2; continue }
            if (v >= 55296 && v <= 56319 && substr(s, i + 6, 2) == "\\u") {
              w = hex4(substr(s, i + 8, 4))
              if (w >= 56320 && w <= 57343) { add(substr(s, i, 12)); i += 12; continue }
            }
            if (v >= 55296 && v <= 57343) { i += 6; continue }
            if (!bad(v)) add(substr(s, i, 6))
            i += 6; continue
          }
          if (d == "\"" || d == "\\" || d == "/") add(c d)
          i += 2; continue
        }
        if (b < 32 || b == 127) { i++; continue }
        if (b < 128) { add(c); i++; continue }
        if (b >= 194 && b <= 223) l = 2; else if (b >= 224 && b <= 239) l = 3; else if (b >= 240 && b <= 244) l = 4; else l = 0
        if (l == 0 || i + l - 1 > n) { i++; continue }
        ok = 1
        for (k = 1; k < l; k++) { x = ord[substr(s, i + k, 1)] + 0; if (x < 128 || x > 191) ok = 0 }
        if (!ok) { i++; continue }
        b2 = ord[substr(s, i + 1, 1)] + 0; b3 = ord[substr(s, i + 2, 1)] + 0
        if (b == 194 && b2 <= 159) { i += l; continue }
        if (b == 216 && b2 == 156) { i += l; continue }
        if (b == 226 && b2 == 128 && (b3 == 142 || b3 == 143 || (b3 >= 170 && b3 <= 174))) { i += l; continue }
        if (b == 226 && b2 == 129 && b3 >= 166 && b3 <= 169) { i += l; continue }
        add(substr(s, i, l)); i += l
      }
    }
    END {
      lo = 1; hi = nt
      while (lo <= hi && tok[lo] == " ") lo++
      while (hi >= lo && tok[hi] == " ") hi--
      if (hi - lo + 1 > max) hi = lo + max - 1
      o = ""
      for (k = lo; k <= hi; k++) o = o tok[k]
      printf "%s", o
    }'
}

# _pr_plan BILLING ORGTYPE ORGTIER USERTIER: the plan id (pro, max, max_5x,
# max_20x, team_standard, team_premium, enterprise) for the fields of the Claude
# login file's oauthAccount; nothing for an API key, no login or an unknown
# organization type. One rule for the plan report and the band's seat. The
# member's own tier (USERTIER) wins over the organization's. Team premium is
# Claude Code's own rule: a Team account whose own tier is Max 5x. Ultra (the
# renamed Max 20x) keeps the id max_20x.
_pr_plan() {
  case "$1" in api | none) return 0 ;; esac
  _pp_tier=$3
  [ -n "$4" ] && _pp_tier=$4
  case "$2" in
    claude_max)
      case "$_pp_tier" in *ultra* | *20x*) echo max_20x ;; *5x*) echo max_5x ;; *) echo max ;; esac ;;
    claude_pro) echo pro ;;
    claude_team)
      if [ "$_pp_tier" = default_claude_max_5x ]; then echo team_premium; else echo team_standard; fi ;;
    claude_enterprise) echo enterprise ;;
  esac
  return 0
}

# aionas_claude_plan_local: the plan id read from this computer's own Claude
# login file (CLAUDE_CONFIG_DIR or home, ~/.claude.json, oauthAccount), with no
# network and nothing kept; nothing when it cannot be told.
aionas_claude_plan_local() {
  _cp_f="${CLAUDE_CONFIG_DIR:-$(aionas_home)}/.claude.json"
  [ -f "$_cp_f" ] || return 0
  _cp_flat=$(aionas_json_flatten "$_cp_f" 2>/dev/null) || return 0
  _cp_fields=$(printf '%s\n' "$_cp_flat" | awk -F '\t' '
    $1 == "oauthAccount.billingType" { bt = $3 }
    $1 == "oauthAccount.organizationType" { ot = $3 }
    $1 == "oauthAccount.organizationRateLimitTier" { otier = $3 }
    $1 == "oauthAccount.userRateLimitTier" && $2 == "s" { utier = $3 }
    END { printf "%s\037%s\037%s\037%s\n", bt, ot, otier, utier }') || return 0
  IFS="$(printf '\037')" read -r _cp_bt _cp_ot _cp_otier _cp_utier <<CPEOF
$_cp_fields
CPEOF
  _pr_plan "$_cp_bt" "$_cp_ot" "$_cp_otier" "$_cp_utier"
}

# aionas_claude_seat_scan: the Claude plan id the one install's own plan
# collector finds (aionas-plan-usage.sh / .ps1 in ~/.aionas/agent/tools: the
# scan that feeds the Seats screen), run here with its own dry run, which
# prints the sample it would send and sends and keeps nothing. Only the
# installed script, by that exact name, never from PATH (as the Cursor
# trigger in lib/cursor.sh). The plan id is the sample's vendor_plan_id; nothing
# when the script is not installed, finds no Claude plan, or prints anything
# else. No detector of its own: the collector's rules are the rules.
aionas_claude_seat_scan() {
  _ss_t="$(aionas_agent_dir)/tools"
  if [ "$(aionas_os)" = windows ]; then
    _ss_p="$_ss_t/aionas-plan-usage.ps1"
    [ -f "$_ss_p" ] && [ ! -L "$_ss_p" ] || return 0
    _ss_out=$("${AIONAS_POWERSHELL:-/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}" \
      -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$_ss_p" sweep -Only claude -DryRun </dev/null 2>/dev/null)
  else
    _ss_p="$_ss_t/aionas-plan-usage.sh"
    [ -f "$_ss_p" ] && [ ! -L "$_ss_p" ] || return 0
    _ss_out=$("${AIONAS_BASH:-/bin/bash}" "$_ss_p" sweep --only claude --dry-run </dev/null 2>/dev/null)
  fi
  _ss_id=$(printf '%s\n' "$_ss_out" | sed -n 's/^PAYLOAD claude_code .*"vendor_plan_id":"\([a-z0-9_]*\)".*$/\1/p' | head -1)
  case "$_ss_id" in
    pro | max | max_5x | max_20x | team_standard | team_premium | enterprise) printf '%s' "$_ss_id" ;;
  esac
  return 0
}

# aionas_claude_seat_record: keep the seat the band shows, "<plan>|<epoch>" in
# savings/seat.last: the collector's scan first, else the plugin's own reading
# of the Claude login file (the plan report's rule); nothing kept (and an
# older record removed) when neither knows (F10). Local only, nothing is sent.
aionas_claude_seat_record() {
  _sr_f="$(aionas_savings_dir)/seat.last"
  # The login-file reading goes down first and quickly, so a hook that is cut
  # short during the slower collector scan (a cold PowerShell on Windows) never
  # loses it; the scan, when it finds a plan, then replaces it.
  _sr_p=$(aionas_claude_plan_local)
  if [ -n "$_sr_p" ]; then
    aionas_mkdir "$(aionas_savings_dir)" && printf '%s|%s\n' "$_sr_p" "$(aionas_now)" | aionas_write_atomic "$_sr_f" 2>/dev/null
  fi
  _sr_s=$(aionas_claude_seat_scan)
  if [ -n "$_sr_s" ]; then
    aionas_mkdir "$(aionas_savings_dir)" && printf '%s|%s\n' "$_sr_s" "$(aionas_now)" | aionas_write_atomic "$_sr_f" 2>/dev/null
  elif [ -z "$_sr_p" ]; then
    rm -f "$_sr_f" 2>/dev/null
    aionas_local_count seat_scan_none
  fi
  return 0
}
