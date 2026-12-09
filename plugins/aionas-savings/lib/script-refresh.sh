# aionas-savings helpers for hooks/script-refresh.sh (AIO-904). Sourced by that
# hook only (not by aionas.sh). POSIX sh; also bash 3.2 and Git Bash.
# Nothing here runs a program found on PATH, and nothing here touches the
# network.

# The only names this feature may ever touch. ONE list (the release step fills
# it from the final manifest, in manifest order): a name outside it is skipped.
# Scripts (stamped) first, then the helpers the install keeps in
# ~/.aionas/agent, then the five scanner builds (kind "binary", no stamp).
AIONAS_SR_NAMES="aionas-plan-usage.sh aionas-statusline-tap.sh aionas-plan-usage.ps1 aionas-statusline-tap.ps1 aionas-cursor-hooks-reporter.sh aionas-cursor-hooks-reporter.ps1 otel-headers.sh otel-headers.ps1 api-key-helper.sh api-key-helper.ps1 aionas-scan-darwin-arm64 aionas-scan-darwin-amd64 aionas-scan-linux-arm64 aionas-scan-linux-amd64 aionas-scan-windows-amd64.exe"
# How many manifest entries one run reads (the release step raises it to fit
# the final manifest).
AIONAS_SR_MAX_ENTRIES=24
# A scanner build is named aionas-scan-<os>-<arch>[.exe]; it is installed as
# tools/aionas-scan[.exe] (lib/os-arch.sh), so only this computer's build is
# ever looked at. These helpers live in the agent folder itself, never in tools/.
AIONAS_SR_BIN_PREFIX="aionas-scan-"
AIONAS_SR_HELPERS="otel-headers.sh otel-headers.ps1 api-key-helper.sh api-key-helper.ps1"
# A scanner is a few MB; the cap and the time are the download's own.
AIONAS_SR_BIN_MAX_BYTES=33554432
AIONAS_SR_BIN_MAX_SECONDS=25

# aionas_sr_name_ok NAME: exit 0 for exactly one of the listed names.
aionas_sr_name_ok() {
  printf '%s\n' "${1:-}" | LC_ALL=C grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$' || return 1
  case " $AIONAS_SR_NAMES " in *" $1 "*) return 0 ;; esac
  return 1
}

# aionas_sr_kind NAME: script | binary (a scanner build).
aionas_sr_kind() {
  case "$1" in "$AIONAS_SR_BIN_PREFIX"*) echo binary ;; *) echo script ;; esac
}

# aionas_sr_dest NAME: where NAME lives on this computer, relative to the agent
# folder (~/.aionas/agent): tools/<name> for a script, <name> for a helper,
# tools/aionas-scan[.exe] for this computer's scanner build. Exit 1 (nothing
# printed) for a scanner build of another computer or an unknown computer.
aionas_sr_dest() {
  case "$(aionas_sr_kind "$1")" in
    binary)
      [ "$(aionas_scan_asset_name 2>/dev/null)" = "$1" ] || return 1
      echo "tools/$(aionas_scan_installed_name)"
      ;;
    *)
      case " $AIONAS_SR_HELPERS " in *" $1 "*) echo "$1" ;; *) echo "tools/$1" ;; esac
      ;;
  esac
}

# aionas_sr_bin_version FILE: the version the sidecar next to a scanner binary
# records (a binary has no stamp line). Prints nothing when there is none.
aionas_sr_bin_version() {
  sed -n '1p' "$1.version" 2>/dev/null | tr -d '\r'
}

# aionas_sr_allowed_bin ALLOWLIST NAME FILE: exit 0 only when the sha256 of the
# binary FILE is listed for NAME in the shipped allow-list ("<name> <sha256>").
aionas_sr_allowed_bin() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  _ab_h=$(aionas_sr_sha256 "$3") || return 1
  LC_ALL=C awk -v n="$2" -v h="$_ab_h" '$1 == n && $2 == h && NF == 2 { f = 1 } END { exit f ? 0 : 1 }' "$1"
}

# aionas_sr_version_ok VALUE: a stamp that can be told apart and compared.
aionas_sr_version_ok() {
  case "$1" in '__AIONAS_RELEASE__') return 1 ;; esac
  printf '%s\n' "$1" | LC_ALL=C grep -Eq '^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$'
}

# aionas_sr_sha_ok VALUE: 64 lowercase hex digits.
aionas_sr_sha_ok() {
  printf '%s\n' "$1" | LC_ALL=C grep -Eq '^[0-9a-f]{64}$'
}

# aionas_sr_sha256 FILE: print the file's sha256 (lowercase hex, as every tool
# below prints it; an uppercase digest fails aionas_sr_sha_ok, and the digest
# never passes through a PATH tool). The hash tool is looked up at fixed system paths only, never on PATH: a project could put
# its own sha256sum there and have it vouch for a file. Exit 1, printing
# nothing, when there is none (the refresh then installs nothing).
# AIONAS_SHA256_BIN replaces the lookup in tests, as AIONAS_CURL does for curl.
aionas_sr_sha256() {
  _sr_h=""
  if [ -n "${AIONAS_SHA256_BIN:-}" ]; then
    [ -x "$AIONAS_SHA256_BIN" ] || return 1
    _sr_h=$("$AIONAS_SHA256_BIN" "$1" 2>/dev/null)
  elif [ -x /usr/bin/sha256sum ]; then
    _sr_h=$(/usr/bin/sha256sum "$1" 2>/dev/null)
  elif [ -x /sbin/sha256sum ]; then
    _sr_h=$(/sbin/sha256sum "$1" 2>/dev/null)
  elif [ -x /usr/bin/shasum ]; then
    _sr_h=$(/usr/bin/shasum -a 256 "$1" 2>/dev/null)
  elif [ -x /usr/bin/openssl ]; then
    _sr_h=$(/usr/bin/openssl dgst -sha256 -r "$1" 2>/dev/null)
  else
    return 1
  fi
  _sr_h=${_sr_h%% *}
  aionas_sr_sha_ok "$_sr_h" || return 1
  printf '%s\n' "$_sr_h"
}

# aionas_sr_stamp FILE [NAME]: the release stamp inside a script, from its one
# `AIONAS_RELEASE='<stamp>'` line (PowerShell: `$AIONAS_RELEASE = '<stamp>'`).
# The file is only read, never sourced or run. Prints nothing when there is no
# such line. NAME (default FILE) decides the kind by its extension, for a
# downloaded temp file whose own name ends in .tmp.<pid>.
aionas_sr_stamp() {
  case "${2:-$1}" in
    *.ps1) _sr_pat="^[\$]AIONAS_RELEASE = '[^']*'\$" ;;
    *) _sr_pat="^AIONAS_RELEASE='[^']*'\$" ;;
  esac
  tr -d '\r' <"$1" 2>/dev/null | LC_ALL=C grep -a -m 1 -E "$_sr_pat" | sed -e "s/^[^']*'//" -e "s/'\$//"
  return 0
}

# aionas_sr_allowed ALLOWLIST NAME FILE TMP (AIO-1072, finding 2): exit 0 only
# when the script in FILE is one the plugin release vouches for. The gateway
# serves the script with its release stamp written into the one release line
# (the line aionas_sr_stamp reads), so that line is set back to the
# placeholder __AIONAS_RELEASE__ (into TMP, removed here), and the sha256 of
# the result must be listed for NAME in ALLOWLIST ("<name> <sha256>" lines,
# shipped inside the plugin; # comments). The gateway can then pick the stamp,
# never the code. No allow-list, no hash tool or no match: exit 1.
aionas_sr_allowed() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  case "$2" in *.ps1) _sa_k=ps ;; *) _sa_k=sh ;; esac
  (umask 077; set -C; : >"$4") 2>/dev/null || return 1
  # The lines are written joined by "\n"; a final newline is added back only
  # when FILE ends with one (awk would add it), so the bytes stay the same.
  LC_ALL=C awk -v k="$_sa_k" '
    {
      l = $0; cr = ""
      if (substr(l, length(l)) == "\r") { cr = "\r"; l = substr(l, 1, length(l) - 1) }
      if (!done) {
        if (k == "ps" && l ~ /^[$]AIONAS_RELEASE = \047[^\047]*\047$/) { l = "$AIONAS_RELEASE = \047__AIONAS_RELEASE__\047"; done = 1 }
        else if (k == "sh" && l ~ /^AIONAS_RELEASE=\047[^\047]*\047$/) { l = "AIONAS_RELEASE=\047__AIONAS_RELEASE__\047"; done = 1 }
      }
      printf "%s%s%s", (NR > 1 ? "\n" : ""), l, cr
    }' "$3" >>"$4" 2>/dev/null || { rm -f "$4"; return 1; }
  [ -n "$(tail -c 1 "$3" 2>/dev/null)" ] || printf '\n' >>"$4"
  _sa_h=$(aionas_sr_sha256 "$4")
  rm -f "$4"
  [ -n "$_sa_h" ] || return 1
  LC_ALL=C awk -v n="$2" -v h="$_sa_h" '$1 == n && $2 == h && NF == 2 { f = 1 } END { exit f ? 0 : 1 }' "$1"
}
