# aionas-savings: leftovers of earlier Aionas installs (wave 34, AIO-1143).
# Sourced by hooks/leftover-cleanup.sh after aionas.sh, script-refresh.sh and
# os-arch.sh. A CLOSED list of items, each one identified by something the
# install itself left (its own marker file, the label inside its own plist, its
# own file names); nothing outside the list is ever looked at, and a thing
# without its marker is never touched:
#   launchd.cc-usage-poll[.pre-reset-check]  the old quota poller's launchd agents
#                  (macOS): the plist must contain its own label
#   cc-usage-poll_files   the poller's files in <claude dir>/cc-usage-poll, the
#                  folder only when it is left empty; marker = the poller's own
#                  cc_usage_poll.py or statusline_tap.sh sits there
#   skills_copy    the skills-folder copy of this plugin the install placed
#                  when GitHub was unreachable: marker state/backup/cc-savings-skills.ours;
#                  only while the marketplace plugin is active in this session
#   pin.effort / pin.subagent   env.CLAUDE_CODE_EFFORT_LEVEL and
#                  env.CLAUDE_CODE_SUBAGENT_MODEL in settings.json, only while
#                  the value still equals what the marker (state/backup/cc-savings.ours)
#                  says the install wrote ("ours"); the value it replaced
#                  ("prev") comes back, else the key goes (through
#                  aionas_settings_edit: backup, changed-since-read guard)
#   prev.<name>    a script's <name>.prev left from an earlier refresh day
# Removal is by exact name, one file at a time (rm -f --, rmdir of one empty
# folder): never a recursive delete. Only names are ever reported; no path, no
# value.

AIONAS_LO_POLLER_FILES="cc_usage_poll.py statusline_tap.sh ai.aionas.cc-usage-poll.plist.template gateway_virtual_key poll.log rate-limits.jsonl pre_reset_state.json"
AIONAS_LO_LABELS="ai.aionas.cc-usage-poll ai.aionas.cc-usage-poll.pre-reset-check"

# _lo_word VALUE [SLASH]: 1..64 characters of letters, digits and . _ : - (and /
# with SLASH=1), nothing else. Plain case patterns, no "LC_ALL=C cmd" prefix:
# bash 5.3 can silently end a command substitution that repeats one.
_lo_word() {
  case "${1:-}" in '') return 1 ;; esac
  [ ${#1} -le 128 ] || return 1
  if [ "${2:-}" = 1 ]; then
    case "$1" in /* | */ | *//* | *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:/-]*) return 1 ;; esac
  else
    [ ${#1} -le 64 ] || return 1
    case "$1" in *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-]*) return 1 ;; esac
  fi
  return 0
}

# _lo_item NAME: record one item (one name per line in $_lo_out).
_lo_item() {
  _lo_out=${_lo_out:+$_lo_out
}$1
}

# aionas_leftovers_run MODE: MODE is list (nothing is changed) or remove.
# Prints the item names found (list) or removed (remove), one per line, and
# returns 1 when a removal failed.
aionas_leftovers_run() {
  _lo_mode=$1
  _lo_out=""
  _lo_fail=0
  _lo_claude=$(aionas_unused_claude_dir)
  _lo_state="$(aionas_agent_dir)/state/backup"
  [ -n "$_lo_claude" ] && [ -n "$_lo_state" ] || return 0
  _lo_launchd
  _lo_poller_files
  _lo_skills_copy
  _lo_pins
  _lo_prevs
  [ -z "$_lo_out" ] || printf '%s\n' "$_lo_out"
  return "$_lo_fail"
}

# _lo_rm FILE: remove one regular file by its exact name; fail when it is
# still there afterwards.
_lo_rm() {
  rm -f -- "${1:?}" 2>/dev/null
  if [ -e "$1" ] || [ -L "$1" ]; then _lo_fail=1; return 1; fi
  return 0
}

_lo_launchd() {
  [ "$(aionas_os)" = darwin ] || return 0
  _ll_dir="$(aionas_home)/Library/LaunchAgents"
  for _ll_l in $AIONAS_LO_LABELS; do
    _ll_f="$_ll_dir/$_ll_l.plist"
    [ -f "$_ll_f" ] && [ ! -L "$_ll_f" ] || continue
    grep -aFq "<string>$_ll_l</string>" "$_ll_f" 2>/dev/null || continue
    _ll_n="launchd.${_ll_l#ai.aionas.}"
    if [ "$_lo_mode" = remove ]; then
      # Unload first (as the install's own retire step does); a failure to unload
      # does not stop the file going: launchd drops it at the next login.
      "${AIONAS_LAUNCHCTL:-/bin/launchctl}" bootout "gui/$(/usr/bin/id -u 2>/dev/null)/$_ll_l" >/dev/null 2>&1 || true
      _lo_rm "$_ll_f" || continue
      aionas_local_count "leftover_removed.$_ll_n"
    fi
    _lo_item "$_ll_n"
  done
}

_lo_poller_files() {
  _lp_d="$_lo_claude/cc-usage-poll"
  [ -d "$_lp_d" ] && [ ! -L "$_lp_d" ] || return 0
  { [ -f "$_lp_d/cc_usage_poll.py" ] && [ ! -L "$_lp_d/cc_usage_poll.py" ]; } ||
    { [ -f "$_lp_d/statusline_tap.sh" ] && [ ! -L "$_lp_d/statusline_tap.sh" ]; } || return 0
  _lp_any=""
  for _lp_n in $AIONAS_LO_POLLER_FILES; do
    [ -f "$_lp_d/$_lp_n" ] && [ ! -L "$_lp_d/$_lp_n" ] || continue
    _lp_any=1
    if [ "$_lo_mode" = remove ]; then
      _lo_rm "$_lp_d/$_lp_n" || continue
      aionas_local_count leftover_removed.cc-usage-poll_files
    fi
  done
  [ -z "$_lp_any" ] && return 0
  if [ "$_lo_mode" = remove ]; then rmdir -- "${_lp_d:?}" 2>/dev/null; fi
  _lo_item cc-usage-poll_files
}

# The copy is the install's only when its marker says so: the marker's dir line
# is the skills folder of this plugin, every file line a plain relative name.
_lo_skills_copy() {
  _ls_m="$_lo_state/cc-savings-skills.ours"
  [ -f "$_ls_m" ] && [ ! -L "$_ls_m" ] || return 0
  # Active in this session: a hook of the marketplace plugin is running, and it
  # is not running out of the skills copy itself.
  _ls_root=${CLAUDE_PLUGIN_ROOT:-}
  _ls_copy="$_lo_claude/skills/aionas-savings"
  [ -n "$_ls_root" ] && [ -d "$_ls_root" ] || return 0
  case "$_ls_root/" in "$_ls_copy"/*) return 0 ;; esac
  _ls_dir="" _ls_parent=no
  while IFS="$(printf '\t')" read -r _ls_k _ls_v; do
    case "$_ls_k" in dir) _ls_dir=$_ls_v ;; parent) _ls_parent=$_ls_v ;; esac
  done <"$_ls_m"
  [ "$_ls_dir" = "$_ls_copy" ] && [ -d "$_ls_copy" ] && [ ! -L "$_ls_copy" ] || return 0
  if [ "$_lo_mode" = remove ]; then
    _ls_dirs=""
    while IFS="$(printf '\t')" read -r _ls_k _ls_v; do
      [ "$_ls_k" = file ] || continue
      _lo_word "$_ls_v" 1 || continue
      case "/$_ls_v/" in */../* | */./*) continue ;; esac
      if [ -f "$_ls_copy/$_ls_v" ] && [ ! -L "$_ls_copy/$_ls_v" ]; then _lo_rm "$_ls_copy/$_ls_v"; fi
      _ls_x=$(dirname "$_ls_v")
      while [ "$_ls_x" != . ]; do
        _ls_dirs="$_ls_dirs$_ls_x
"
        _ls_x=$(dirname "$_ls_x")
      done
    done <"$_ls_m"
    # Folders left empty, deepest first (rmdir only removes an empty one).
    _ls_sorted=$(printf '%s' "$_ls_dirs" | awk -F/ 'NF { print NF " " $0 }' | sort -rn | uniq | cut -d' ' -f2-)
    while IFS= read -r _ls_x; do
      [ -n "$_ls_x" ] || continue
      rmdir -- "${_ls_copy:?}/${_ls_x:?}" 2>/dev/null
    done <<EOF
$_ls_sorted
EOF
    rmdir -- "${_ls_copy:?}" 2>/dev/null
    if [ "$_ls_parent" = yes ]; then rmdir -- "${_lo_claude:?}/skills" 2>/dev/null; fi
    # A file the member added there stays, with its folder; the copy the install
    # placed is gone either way, so the marker goes too.
    _lo_rm "$_ls_m" || return 0
    aionas_local_count leftover_removed.skills_copy
  fi
  _lo_item skills_copy
}

# _lo_pin MARKER_FLAT SETTINGS_FLAT KEY ITEM: one env pin of the install.
_lo_pin() {
  _lq_mp="keys.env.$3"
  [ "$(printf '%s\n' "$1" | aionas_json_type "$_lq_mp.ours")" = s ] || return 0
  _lq_ours=$(printf '%s\n' "$1" | aionas_json_get "$_lq_mp.ours")
  [ "$(printf '%s\n' "$2" | aionas_json_type "env.$3")" = s ] || return 0
  [ "$(printf '%s\n' "$2" | aionas_json_get "env.$3")" = "$_lq_ours" ] || return 0
  _lq_prev=""
  _lq_has=""
  if printf '%s\n' "$1" | aionas_json_type "$_lq_mp.prev" >/dev/null 2>&1; then
    [ "$(printf '%s\n' "$1" | aionas_json_type "$_lq_mp.prev")" = s ] || return 0
    _lq_prev=$(printf '%s\n' "$1" | aionas_json_get "$_lq_mp.prev")
    _lo_word "$_lq_prev" || return 0
    _lq_has=1
  fi
  if [ "$_lo_mode" = remove ]; then
    if [ -n "$_lq_has" ]; then
      aionas_settings_edit "$_lo_sj" set-str "$_lq_prev" env "$3"
    else
      aionas_settings_edit "$_lo_sj" del-key "" env "$3"
    fi
    case $? in 0) ;; 10) return 0 ;; *) _lo_fail=1; return 0 ;; esac
    # The entry leaves the marker, as the install's own take-back does.
    aionas_settings_edit "$_lo_mark" del-key "" keys "env.$3" >/dev/null 2>&1 || true
    aionas_local_count "leftover_removed.$4"
  fi
  _lo_item "$4"
}

_lo_pins() {
  _lo_mark="$_lo_state/cc-savings.ours"
  _lo_sj=$(aionas_settings_json)
  [ -f "$_lo_mark" ] && [ ! -L "$_lo_mark" ] && [ -f "$_lo_sj" ] || return 0
  _lr_m=$(aionas_json_flatten "$_lo_mark" 2>/dev/null) || return 0
  _lr_s=$(aionas_json_flatten "$_lo_sj" 2>/dev/null) || return 0
  _lo_pin "$_lr_m" "$_lr_s" CLAUDE_CODE_EFFORT_LEVEL pin.effort
  _lo_pin "$_lr_m" "$_lr_s" CLAUDE_CODE_SUBAGENT_MODEL pin.subagent
}

# A .prev copy is for one day: the refresh stamps that day in
# savings/script-refresh.prevday; a .prev from an earlier day is stale.
_lo_prevs() {
  _lv_pd=$(cat "$(aionas_savings_dir)/script-refresh.prevday" 2>/dev/null)
  [ "$_lv_pd" = "$(aionas_day_utc)" ] && return 0
  for _lv_n in $AIONAS_SR_NAMES; do
    _lv_d=$(aionas_sr_dest "$_lv_n") || continue
    _lv_f="$(aionas_agent_dir)/$_lv_d.prev"
    [ -f "$_lv_f" ] && [ ! -L "$_lv_f" ] || continue
    if [ "$_lo_mode" = remove ]; then
      _lo_rm "$_lv_f" || continue
      aionas_local_count leftover_removed.prev
    fi
    _lo_item "prev.$_lv_n"
  done
}
