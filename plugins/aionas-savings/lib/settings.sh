# aionas-savings: the ONE guarded editor for the person's Claude Code (and
# Cursor) JSON settings files (wave 34, foundation F). Every write that changes
# a file on the computer goes through aionas_settings_edit: settings_fix and the
# autoUpdate flip (P3a), the settings part of leftover cleanup (P2), the Cursor
# hooks.json entry (P4). Sourced via aionas.sh; needs lib/unused.sh (the
# surgical JSON editor of AIO-861, which keeps every byte outside the edited
# spot as it was).
#
# What every edit gets:
#   - the guard of aionas_unused_jedit: the new file replaces FILE only if
#     FILE is unchanged since it was read (checksum and mtime, compared right
#     before the rename), all or nothing, same mode; a symlinked FILE is
#     replaced at its target, a link to a link is left alone;
#   - a backup of the file as it was, savings/backup/<file name>.<epoch>
#     (0600, the 3 newest per file name are kept, removed by exact name);
#   - a local counter per applied key (savings/counters/settings_applied.<key>,
#     never sent);
#   - one log line in savings/settings.log with KEY NAMES only (never a value):
#     epoch, op, file name, key path, result; the last 200 lines are kept;
#   - refusals, in code, whatever the caller or a policy asks:
#       * any key named ANTHROPIC_BASE_URL, apiKeyHelper, ANTHROPIC_API_KEY or
#         ANTHROPIC_AUTH_TOKEN (any case, at any depth, also inside a value
#         being written): routing and who pays are never touched;
#       * under extraKnownMarketplaces: anything but a key at depth 3 or more
#         (marketplace, then its own key), and any key containing "source" or
#         "ref" (W34-8: editing a marketplace source or ref makes Claude Code
#         lose the marketplace; only autoUpdate may change);
#     and, as a belt, the edit is dropped when any of those protected values
#     reads differently after it (so a write of a whole parent object, or a
#     delete of one, cannot drop them either).
#
# aionas_settings_edit FILE OP VAL KEY...
#   OP  set-str  set the member to the string VAL (raw JSON string text)
#       set-raw  set the member to the JSON value VAL (one line: true, false,
#                a number, null, an object or array)
#       del-key  remove the member (VAL is ignored; pass "")
#       add-item make the string VAL an item of the array at the member
#       del-item remove the string VAL from the array at the member
#   KEY  object keys from the root, each as raw JSON text.
#   Exit 0 changed, 10 nothing to change, 2 invalid JSON in FILE, 4 FILE has
#   another kind of value where the edit goes (left alone), 1 not written
#   (changed since read, a link to a link, no private state folder), 5 refused.
AIONAS_SETTINGS_FORBIDDEN="anthropic_base_url apikeyhelper anthropic_api_key anthropic_auth_token"

[ -n "${AIONAS_UNUSED_TAB:-}" ] || . "$AIONAS_LIB/unused.sh"

# aionas_settings_json: the person's Claude Code settings.json (honours
# CLAUDE_CONFIG_DIR like Claude Code does).
aionas_settings_json() { aionas_unused_settings_json; }

# _aionas_settings_pre_swap FILE: runs just before the swap (a no-op; tests
# redefine it to play another writer).
_aionas_settings_pre_swap() { :; }

aionas_settings_edit() {
  _se_f=$1; _se_op=$2; _se_val=$3
  shift 3 2>/dev/null || return 5
  [ $# -ge 1 ] || return 5
  case "$_se_op" in set-str | set-raw | del-key | add-item | del-item) ;; *) return 5 ;; esac
  if _aionas_settings_refused "$@"; then
    _aionas_settings_log "$_se_op" "$_se_f" refused "$@"
    return 5
  fi
  if [ "$_se_op" = set-raw ]; then
    case "$_se_val" in *"
"* | '') _aionas_settings_log "$_se_op" "$_se_f" refused "$@"; return 5 ;; esac
    _se_vflat=$(printf '%s' "$_se_val" | aionas_json_flatten 2>/dev/null) || {
      _aionas_settings_log "$_se_op" "$_se_f" refused "$@"
      return 5
    }
    if printf '%s\n' "$_se_vflat" | _aionas_settings_value_refused "$@"; then
      _aionas_settings_log "$_se_op" "$_se_f" refused "$@"
      return 5
    fi
  fi
  aionas_mkdir "$(aionas_savings_dir)" || return 1
  if [ -L "$_se_f" ]; then
    _se_l=$(readlink "$_se_f" 2>/dev/null) || return 1
    case "$_se_l" in /*) ;; *) _se_l="$(dirname "$_se_f")/$_se_l" ;; esac
    [ ! -L "$_se_l" ] && [ -f "$_se_l" ] || return 1
    _se_f=$_se_l
  fi
  [ -d "$(dirname "$_se_f")" ] || aionas_mkdir "$(dirname "$_se_f")" || return 1
  _se_new=$(mktemp "$(dirname "$_se_f")/.aionas-tmp.XXXXXX" 2>/dev/null) || return 1
  _se_fp=$(aionas_unused_fp "$_se_f")
  _aionas_settings_apply "$_se_f" "$_se_op" "$_se_val" "$@" >"$_se_new"
  _se_rc=$?
  if [ $_se_rc -ne 0 ]; then
    rm -f "$_se_new"
    [ $_se_rc -eq 10 ] || _aionas_settings_log "$_se_op" "$_se_f" "rc$_se_rc" "$@"
    return $_se_rc
  fi
  if ! aionas_json_flatten "$_se_new" >/dev/null 2>&1; then
    rm -f "$_se_new"; _aionas_settings_log "$_se_op" "$_se_f" rc2 "$@"; return 2
  fi
  if [ "$(_aionas_settings_protected "$_se_f")" != "$(_aionas_settings_protected "$_se_new")" ]; then
    rm -f "$_se_new"; _aionas_settings_log "$_se_op" "$_se_f" refused "$@"; return 5
  fi
  _se_mode=$(stat -c %a "$_se_f" 2>/dev/null || stat -f %Lp "$_se_f" 2>/dev/null)
  _aionas_settings_pre_swap "$_se_f"
  if [ -f "$_se_f" ]; then
    _aionas_settings_backup "$_se_f" || { rm -f "$_se_new"; return 1; }
  fi
  if [ "$(aionas_unused_fp "$_se_f")" != "$_se_fp" ]; then
    rm -f "$_se_new"; _aionas_settings_log "$_se_op" "$_se_f" changed_since_read "$@"; return 1
  fi
  mv -f "$_se_new" "$_se_f" || { rm -f "$_se_new"; return 1; }
  case "$_se_mode" in [0-7][0-7][0-7]) chmod "$_se_mode" "$_se_f" 2>/dev/null ;; esac
  _se_k=$(_aionas_settings_name "$(eval "printf '%s' \"\${$#}\"")")
  aionas_local_count settings_applied
  aionas_local_count "settings_applied.$_se_k"
  _aionas_settings_log "$_se_op" "$_se_f" changed "$@"
  return 0
}

# _aionas_settings_refused KEY...: exit 0 when the key path is never edited.
_aionas_settings_refused() {
  _sr_n=0
  _sr_first=$1
  for _sr_k in "$@"; do
    _sr_n=$((_sr_n + 1))
    _sr_lk=$(printf '%s' "$_sr_k" | tr 'A-Z' 'a-z')
    case " $AIONAS_SETTINGS_FORBIDDEN " in *" $_sr_lk "*) return 0 ;; esac
    if [ "$_sr_first" = extraKnownMarketplaces ] && [ $_sr_n -ge 2 ]; then
      case "$_sr_lk" in *source* | *ref*) return 0 ;; esac
    fi
  done
  [ "$_sr_first" = extraKnownMarketplaces ] && [ $_sr_n -lt 3 ] && return 0
  return 1
}

# _aionas_settings_value_refused KEY... (flattened value on stdin): exit 0
# when a value to write names a protected key.
_aionas_settings_value_refused() {
  awk -F '\t' -v forb="$AIONAS_SETTINGS_FORBIDDEN" -v emk="$( [ "$1" = extraKnownMarketplaces ] && echo 1)" '
    BEGIN { n = split(forb, f, " "); for (i = 1; i <= n; i++) bad[f[i]] = 1 }
    { k = split($1, s, "."); for (i = 1; i <= k; i++) { l = tolower(s[i]); if (l in bad || (emk && l ~ /source|ref/)) hit = 1 } }
    END { exit hit ? 0 : 1 }'
}

# _aionas_settings_protected FILE: the protected values of FILE (see the top),
# flattened, for a before/after comparison. A missing FILE prints nothing.
_aionas_settings_protected() {
  [ -f "$1" ] || return 0
  aionas_json_flatten "$1" 2>/dev/null | awk -F '\t' -v forb="$AIONAS_SETTINGS_FORBIDDEN" '
    BEGIN { n = split(forb, f, " "); for (i = 1; i <= n; i++) bad[f[i]] = 1 }
    {
      k = split($1, s, "."); keep = 0
      for (i = 1; i <= k; i++) {
        l = tolower(s[i])
        if (l in bad) keep = 1
        if (s[1] == "extraKnownMarketplaces" && i >= 3 && l ~ /source|ref/) keep = 1
      }
      if (keep) print
    }'
}

# _aionas_settings_apply FILE OP VAL KEY...: the new file on stdout (exit 0),
# or exit 10 / 2 / 4 / 1 as aionas_settings_edit.
_aionas_settings_apply() {
  _sa_f=$1; _sa_op=$2; _sa_val=$3; shift 3
  case "$_sa_op" in
    set-str | add-item | del-item)
      aionas_unused_j "$_sa_op" "$_sa_f" "$_sa_val" "$@"
      return $?
      ;;
  esac
  # set-raw and del-key: unused-json.awk sets a unique placeholder string at
  # the spot (it parses and finds the member, creating parents when needed),
  # then the placeholder is replaced by the raw value, or the member removed.
  _sa_s="__aionas_settings_${$}_${RANDOM:-0}${RANDOM:-0}__"
  if [ -f "$_sa_f" ] && grep -Fq "$_sa_s" "$_sa_f"; then return 1; fi
  if [ "$_sa_op" = del-key ]; then
    _sa_last=$(eval "printf '%s' \"\${$#}\"")
    _sa_parent=""
    _sa_i=0
    for _sa_k in "$@"; do
      _sa_i=$((_sa_i + 1))
      [ $_sa_i -lt $# ] && _sa_parent=${_sa_parent:+$_sa_parent$AIONAS_UNUSED_TAB}$_sa_k
    done
    [ -f "$_sa_f" ] || return 10
    if [ -z "$_sa_parent" ]; then
      _sa_m=$(AU_OP=members AU_PATH="" AU_VAL="" awk -f "$AIONAS_LIB/unused-json.awk" "$_sa_f") || return $?
    else
      _sa_m=$(AU_OP=members AU_PATH="$_sa_parent" AU_VAL="" awk -f "$AIONAS_LIB/unused-json.awk" "$_sa_f") || return $?
    fi
    printf '%s\n' "$_sa_m" | cut -f1 | grep -Fxq -- "$_sa_last" || return 10
  fi
  _sa_tmp=$(aionas_unused_j set-str "$_sa_f" "$_sa_s" "$@")
  _sa_rc=$?
  [ $_sa_rc -eq 0 ] || return $_sa_rc
  _sa_out=$(mktemp "$(aionas_savings_dir)/.settings-apply.XXXXXX" 2>/dev/null) || return 1
  printf '%s\n' "$_sa_tmp" | AS_SENT="\"$_sa_s\"" AS_VAL="$_sa_val" AS_OP="$_sa_op" AS_KEY="$(eval "printf '%s' \"\${$#}\"")" awk '
    BEGIN { sent = ENVIRON["AS_SENT"]; val = ENVIRON["AS_VAL"]; op = ENVIRON["AS_OP"]; key = "\"" ENVIRON["AS_KEY"] "\"" }
    { t = t $0 "\n" }
    function ws(c) { return c == " " || c == "\t" || c == "\r" || c == "\n" }
    END {
      i = index(t, sent)
      if (i == 0) exit 1
      e = i + length(sent)
      if (op == "set-raw") { printf "%s", substr(t, 1, i - 1) val substr(t, e); exit 0 }
      j = i - 1; while (j > 0 && ws(substr(t, j, 1))) j--
      if (substr(t, j, 1) != ":") exit 1
      j--; while (j > 0 && ws(substr(t, j, 1))) j--
      s = j - length(key) + 1
      if (s < 1 || substr(t, s, length(key)) != key) exit 1
      p = s - 1; while (p > 0 && ws(substr(t, p, 1))) p--
      q = e; while (q <= length(t) && ws(substr(t, q, 1))) q++
      pc = substr(t, p, 1); qc = substr(t, q, 1)
      if (pc == ",") printf "%s", substr(t, 1, p - 1) substr(t, e)
      else if (qc == ",") { q++; while (q <= length(t) && ws(substr(t, q, 1))) q++; printf "%s", substr(t, 1, s - 1) substr(t, q) }
      else if (pc == "{" && qc == "}") printf "%s", substr(t, 1, p) substr(t, q)
      else exit 1
    }' >"$_sa_out" 2>/dev/null || { rm -f "$_sa_out"; return 1; }
  # Same bytes as before: nothing to change.
  if [ -f "$_sa_f" ] && cmp -s "$_sa_f" "$_sa_out"; then
    rm -f "$_sa_out"; return 10
  fi
  cat "$_sa_out"
  rm -f "$_sa_out"
  return 0
}

# _aionas_settings_backup FILE: copy FILE to savings/backup/<name>.<epoch>
# (an existing copy of the same second is kept), then keep the 3 newest.
_aionas_settings_backup() {
  _sb_d="$(aionas_savings_dir)/backup"
  aionas_mkdir "$_sb_d" || return 1
  _sb_n=$(basename "$1")
  _sb_t=$(aionas_now)
  if [ ! -e "$_sb_d/$_sb_n.$_sb_t" ]; then
    aionas_write_atomic "$_sb_d/$_sb_n.$_sb_t" <"$1" || return 1
  fi
  for _sb_x in "$_sb_d/$_sb_n".*; do
    [ -f "$_sb_x" ] || continue
    case "${_sb_x##*.}" in '' | *[!0-9]*) continue ;; esac
    printf '%s\n' "${_sb_x##*.}"
  done | sort -rn | sed -n '4,$p' | while IFS= read -r _sb_old; do
    rm -f "$_sb_d/$_sb_n.$_sb_old"
  done
  return 0
}

# _aionas_settings_name TEXT: a key name safe for a file name and a log line.
_aionas_settings_name() {
  printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9_.:-' '_' | cut -c1-64
}

# _aionas_settings_log OP FILE RESULT KEY...: one line, key names only.
_aionas_settings_log() {
  _sl_op=$1; _sl_f=$(_aionas_settings_name "$(basename "$2")"); _sl_r=$3; shift 3
  _sl_p=""
  for _sl_k in "$@"; do _sl_p=${_sl_p:+$_sl_p.}$(_aionas_settings_name "$_sl_k"); done
  _sl_d=$(aionas_savings_dir)
  aionas_mkdir "$_sl_d" || return 0
  {
    tail -n 199 "$_sl_d/settings.log" 2>/dev/null
    printf '%s\t%s\t%s\t%s\t%s\n' "$(aionas_now)" "$_sl_op" "$_sl_f" "$_sl_p" "$_sl_r"
  } | aionas_write_atomic "$_sl_d/settings.log"
  return 0
}
