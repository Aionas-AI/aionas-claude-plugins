#!/usr/bin/env bash
# aionas-savings hook: script-refresh (SessionStart, async). Owner: AIO-904.
# The one install puts the plan collector and the status-line tap in
# ~/.aionas/agent/tools. The plugin updates itself, those scripts did not: this
# hook brings them to the release the gateway serves, so a fix reaches every
# computer without a new install.
#
# At most once per UTC day (the day is stamped BEFORE the manifest request, so
# a failed check is retried the next day only), on an enrolled computer only:
#   1. GET <gateway>/enroll/v1/scripts/manifest (enrollment alias, like every
#      /enroll/v1 call). Only a 200 with valid JSON is used.
#   2. For each of the six fixed names that is ALREADY installed as a regular
#      file, and whose AIONAS_RELEASE stamp differs from the manifest version:
#      download it from the PUBLIC route /api/aionas/onboarding/scripts/<name>
#      WITHOUT the alias, from the enrolled gateway only (https, or http for
#      localhost / 127.0.0.1). No URL is ever taken from the manifest.
#   3. Install it only if the sha256 equals the manifest's (hash tool at a
#      fixed system path, never PATH; none found = nothing installed), a .sh
#      starts with "#!", and the stamp inside the bytes equals the version
#      (else it would never converge), and (AIO-1072, finding 2) the script,
#      with its release line set back to the placeholder, has a sha256 listed
#      for its name in security/script-allowlist.txt, which ships inside this
#      plugin (a GitHub release under code-owner review, not the gateway). A
#      refused script is counted locally (counters/script_refresh_refused,
#      never sent). The new file is written next to the old
#      one and renamed over it (a running bash reads its script lazily, so an
#      in-place write could break it); the old one is kept as <name>.prev
#      until a later day. Any failed check keeps the old file.
# Wave 34 (AIO-1138): the same walk covers the four helpers the install keeps
# in ~/.aionas/agent itself (otel-headers.sh/.ps1, api-key-helper.sh/.ps1:
# only where already present, api-key-helper is never created and nothing in
# settings.json is ever touched) and this computer's scanner build
# (aionas-scan-<os>-<arch>[.exe] in the manifest, installed as
# tools/aionas-scan[.exe], mode 0700). A scanner has no stamp line: the
# manifest version is kept in a sidecar tools/aionas-scan.version, and the
# bytes must equal the manifest's sha256 AND the sha256 the shipped allow-list
# pins for that name. A refused or failed piece is counted locally
# (script_refresh_refused) and written to health/component.<manifest name>;
# each piece that is current records its installed version there too.
# It never writes settings.json, never adds a file other than the temp, .prev
# and version sidecar of an installed name, and never deletes recursively.
# Prints nothing, always exits 0.
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/script-refresh.sh" 2>/dev/null || exit 0
. "$AIONAS_LIB/os-arch.sh" 2>/dev/null || exit 0
cat >/dev/null 2>&1 || true

aionas_enroll_has_alias || exit 0
aionas_enroll_gateway >/dev/null 2>&1 || exit 0
agent="$(aionas_agent_dir)"
tools="$agent/tools"
# Nothing installed, nothing to refresh (and no request is made for it).
_sr_any=""
for _sr_n in $AIONAS_SR_NAMES; do
  _sr_d=$(aionas_sr_dest "$_sr_n") || continue
  [ -f "$agent/$_sr_d" ] && [ ! -L "$agent/$_sr_d" ] && _sr_any=1
done
[ -n "$_sr_any" ] || exit 0
dir=$(aionas_savings_dir)
aionas_mkdir "$dir" || exit 0
today=$(aionas_day_utc)
[ "$(cat "$dir/script-refresh.day" 2>/dev/null)" = "$today" ] && exit 0
aionas_lock_try script-refresh 120 || exit 0

_sr_tmp=""
_sr_mf="$dir/script-refresh.manifest.$$"
_sr_norm="$dir/script-refresh.norm.$$"
# The allow-list next to this hook, never from a variable or the gateway.
_sr_allow="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)/security/script-allowlist.txt"
_sr_finish() {
  if [ -n "$_sr_tmp" ]; then rm -f "$_sr_tmp"; fi
  rm -f "$_sr_mf" "$_sr_norm"
  aionas_lock_release script-refresh
}
trap _sr_finish EXIT
trap 'exit 0' HUP INT TERM

[ "$(cat "$dir/script-refresh.day" 2>/dev/null)" = "$today" ] && exit 0
printf '%s\n' "$today" | aionas_write_atomic "$dir/script-refresh.day" || exit 0

# Yesterday's leftovers, removed by exact name (never recursive): temp files
# of a run that was killed, and the .prev copies once their day has passed.
_sr_prevday=$(cat "$dir/script-refresh.prevday" 2>/dev/null)
for _sr_n in $AIONAS_SR_NAMES; do
  _sr_d=$(aionas_sr_dest "$_sr_n") || continue
  for _sr_f in "$agent/$_sr_d".tmp.*; do
    case "${_sr_f##*.tmp.}" in '' | *[!0-9]*) continue ;; esac
    if [ -e "$_sr_f" ] || [ -L "$_sr_f" ]; then rm -f "$_sr_f"; fi
  done
  if [ "$_sr_prevday" != "$today" ]; then rm -f "$agent/$_sr_d.prev"; fi
done
if [ "$_sr_prevday" != "$today" ]; then rm -f "$dir/script-refresh.prevday"; fi
# A killed run's manifest download: removed by exact matched name, one at a time.
for _sr_f in "$dir"/script-refresh.manifest.* "$dir"/script-refresh.norm.*; do
  case "${_sr_f##*.}" in '' | *[!0-9]*) continue ;; esac
  if [ -f "$_sr_f" ] || [ -L "$_sr_f" ]; then rm -f -- "$_sr_f"; fi
done

# _sr_health NAME STATE VERSION CODE: health/component.<NAME>. A piece that is
# not ok keeps the time it was last ok.
_sr_health() {
  _sh_t=0
  if [ "$2" != ok ]; then
    _sh_t=$(awk -F '\t' 'NR == 1 { print $3; exit }' "$dir/health/component.$1" 2>/dev/null)
    aionas_is_uint "${_sh_t:-x}" || _sh_t=0
  else
    _sh_t=$(aionas_now)
  fi
  aionas_health_set "component.$1" "$2" "${3:--}" "$_sh_t" "${4:--}" >/dev/null 2>&1 || true
}

# _sr_cur_version FILE NAME: the version this computer has for the piece.
_sr_cur_version() {
  if [ "$(aionas_sr_kind "$2")" = binary ]; then aionas_sr_bin_version "$1"; else aionas_sr_stamp "$1"; fi
}

# _sr_one NAME VERSION SHA256: refresh one piece; returns 1 when it kept the
# old one. Writes the health line of the piece.
_sr_one() {
  _so_rel=$(aionas_sr_dest "$1") || return 1
  _so_f="$agent/$_so_rel"
  [ -f "$_so_f" ] && [ ! -L "$_so_f" ] || return 1
  _so_bin=0
  [ "$(aionas_sr_kind "$1")" = binary ] && _so_bin=1
  aionas_sr_version_ok "$2" || return 1
  aionas_sr_sha_ok "$3" || return 1
  _so_cur=$(_sr_cur_version "$_so_f" "$1")
  if [ "$_so_cur" = "$2" ]; then
    # A binary must also still be the bytes the manifest names (the sidecar
    # alone could be stale after the member replaced the file).
    if [ "$_so_bin" = 0 ] || [ "$(aionas_sr_sha256 "$_so_f")" = "$3" ]; then
      _sr_health "$1" ok "$2" -
      return 0
    fi
  fi
  _sr_tmp="$_so_f.tmp.$$"
  (umask 077; set -C; : >"$_sr_tmp") 2>/dev/null || { _sr_tmp=""; return 1; }
  if [ "$_so_bin" = 1 ]; then
    _so_code=$(AIONAS_HTTP_MAXFILE=$AIONAS_SR_BIN_MAX_BYTES AIONAS_HTTP_MAXTIME=$AIONAS_SR_BIN_MAX_SECONDS \
      aionas_http_public GET "/api/aionas/onboarding/scripts/$1" "$_sr_tmp" 2>/dev/null)
  else
    _so_code=$(aionas_http_public GET "/api/aionas/onboarding/scripts/$1" "$_sr_tmp" 2>/dev/null)
  fi
  if [ "$_so_code" != 200 ] || [ ! -s "$_sr_tmp" ]; then
    rm -f "$_sr_tmp"; _sr_tmp=""
    _sr_health "$1" failed "${_so_cur:--}" download_failed
    return 1
  fi
  if [ "$(aionas_sr_sha256 "$_sr_tmp")" != "$3" ]; then
    rm -f "$_sr_tmp"; _sr_tmp=""
    _sr_health "$1" failed "${_so_cur:--}" sha_mismatch
    return 1
  fi
  if [ "$_so_bin" = 0 ] && [ "$(aionas_sr_stamp "$_sr_tmp" "$1")" != "$2" ]; then
    rm -f "$_sr_tmp"; _sr_tmp=""
    _sr_health "$1" failed "${_so_cur:--}" stamp_mismatch
    return 1
  fi
  if [ "$_so_bin" = 1 ]; then
    aionas_sr_allowed_bin "$_sr_allow" "$1" "$_sr_tmp" || _so_pin=1
  else
    aionas_sr_allowed "$_sr_allow" "$1" "$_sr_tmp" "$_sr_norm" || _so_pin=1
  fi
  if [ "${_so_pin:-0}" = 1 ]; then
    _so_pin=0
    rm -f "$_sr_tmp"; _sr_tmp=""
    aionas_local_count script_refresh_refused
    _sr_health "$1" failed "${_so_cur:--}" refused
    return 1
  fi
  case "$1" in
    *.sh) [ "$(head -c 2 "$_sr_tmp")" = '#!' ] || { rm -f "$_sr_tmp"; _sr_tmp=""; _sr_health "$1" failed "${_so_cur:--}" bad_shebang; return 1; } ;;
  esac
  chmod 700 "$_sr_tmp" 2>/dev/null || { rm -f "$_sr_tmp"; _sr_tmp=""; return 1; }
  rm -f "$_so_f.prev"
  if ! (umask 077; cp "$_so_f" "$_so_f.prev") 2>/dev/null; then
    rm -f "$_so_f.prev" "$_sr_tmp"; _sr_tmp=""; return 1
  fi
  chmod 700 "$_so_f.prev" 2>/dev/null
  if ! mv -f "$_sr_tmp" "$_so_f" 2>/dev/null; then
    rm -f "$_so_f.prev" "$_sr_tmp"; _sr_tmp=""; return 1
  fi
  _sr_tmp=""
  if [ "$_so_bin" = 1 ]; then
    printf '%s\n' "$2" | aionas_write_atomic "$_so_f.version" && chmod 600 "$_so_f.version" 2>/dev/null
  fi
  printf '%s\n' "$today" | aionas_write_atomic "$dir/script-refresh.prevday"
  _sr_health "$1" ok "$2" -
  return 0
}

_sr_code=$(aionas_http GET /enroll/v1/scripts/manifest - "$_sr_mf" 2>/dev/null)
[ "$_sr_code" = 200 ] || exit 0
[ "$(wc -c <"$_sr_mf" 2>/dev/null | tr -d ' ')" -le 65536 ] 2>/dev/null || exit 0
_sr_flat=$(aionas_json_flatten "$_sr_mf" 2>/dev/null) || exit 0

# Only a real JSON array is read: an object, or top-level keys that merely
# look like "scripts.0.name", are not a manifest.
[ "$(printf '%s\n' "$_sr_flat" | aionas_json_type scripts)" = a ] || exit 0

_sr_seen=" "
_sr_i=0
while [ "$_sr_i" -lt "$AIONAS_SR_MAX_ENTRIES" ]; do
  _sr_name=$(printf '%s\n' "$_sr_flat" | aionas_json_get "scripts.$_sr_i.name") || break
  _sr_i=$((_sr_i + 1))
  aionas_sr_name_ok "$_sr_name" || continue
  aionas_sr_dest "$_sr_name" >/dev/null || continue # another computer's scanner build
  case "$_sr_seen" in *" $_sr_name "*) continue ;; esac
  _sr_seen="$_sr_seen$_sr_name "
  _sr_k="scripts.$((_sr_i - 1))"
  _sr_ver=$(printf '%s\n' "$_sr_flat" | aionas_json_get "$_sr_k.version") || continue
  _sr_sha=$(printf '%s\n' "$_sr_flat" | aionas_json_get "$_sr_k.sha256") || continue
  [ "$(printf '%s\n' "$_sr_flat" | aionas_json_type "$_sr_k.version")" = s ] || continue
  [ "$(printf '%s\n' "$_sr_flat" | aionas_json_type "$_sr_k.sha256")" = s ] || continue
  _sr_one "$_sr_name" "$_sr_ver" "$_sr_sha" >/dev/null 2>&1
done

# The two fixed health pieces the report reads (component.helpers and
# component.scanner) follow the per-name lines above. A piece the manifest did
# not list this run keeps what it had.
_sr_state() { awk -F '\t' 'NR == 1 { print $1 "\t" $2 "\t" $4; exit }' "$dir/health/component.$1" 2>/dev/null; }
_sr_hs=""; _sr_hbad=""; _sr_hver=""
for _sr_n in $AIONAS_SR_HELPERS; do
  _sr_d=$(aionas_sr_dest "$_sr_n") || continue
  [ -f "$agent/$_sr_d" ] || continue
  _sr_l=$(_sr_state "$_sr_n")
  [ -n "$_sr_l" ] || continue
  _sr_hs=1
  case "$_sr_l" in ok*) _sr_hver=${_sr_hver:-$(printf '%s' "$_sr_l" | cut -f2)} ;; *) _sr_hbad=$(printf '%s' "$_sr_l" | cut -f3) ;; esac
done
if [ -n "$_sr_hs" ]; then
  if [ -n "$_sr_hbad" ]; then _sr_health helpers failed - "$_sr_hbad"; else _sr_health helpers ok "$_sr_hver" -; fi
fi
_sr_sn=$(aionas_scan_asset_name 2>/dev/null)
if [ -n "$_sr_sn" ] && [ -f "$agent/$(aionas_sr_dest "$_sr_sn" 2>/dev/null)" ]; then
  _sr_l=$(_sr_state "$_sr_sn")
  case "$_sr_l" in
    ok*) _sr_health scanner ok "$(printf '%s' "$_sr_l" | cut -f2)" - ;;
    failed*) _sr_health scanner failed - "$(printf '%s' "$_sr_l" | cut -f3)" ;;
  esac
fi
exit 0
