# aionas-savings: the installed-tools list (wave 34, lane P3b; AIO-1141).
# Source it from a hook: . "$AIONAS_LIB/inventory.sh" (after aionas.sh).
#
# A bash port of the one install's detection (aionas-install.sh tool_present /
# measure_billing / build_inventory / write_inventory_json, and its Windows
# twin): which of the twelve AI tools are on this computer and how each is
# paid for. The plugin runs it again so a tool installed after install day
# shows up. Presence comes from files, folders and PATH only; billing comes
# from the few fields the install reads too. Never printed, kept or sent:
# a path, an e-mail, a token, a key, a file's text. The only outputs are the
# closed words below.
#
#   tool_id       claude_code claude_desktop codex cursor copilot_cli
#                 vscode_copilot gemini_cli windsurf aider opencode continue
#                 antigravity (Claude Desktop is not reported on Linux)
#   billing_mode  subscription seat api_key gateway unknown none
#   source        measured | declared (a declared answer comes only from the
#                 install's own ~/.aionas/agent/inventory.json; this code never
#                 asks a question)
#
# Canonical line (what is compared, hashed and kept): tool|present|mode|source
# Test seams: AIONAS_UNAME (aionas_os), AIONAS_INV_APPS_DIR (/Applications),
# AIONAS_INV_LINUX_ROOT (a fake filesystem root for Linux install folders),
# AIONAS_INV_LOCALAPPDATA (Windows %LOCALAPPDATA%, as a Git Bash path),
# AIONAS_INV_PROGRAMFILES, AIONAS_INV_FAIL (tools whose detection "fails"),
# AIONAS_INV_EXTRA_PATH (replaces the extra install folders added to PATH).

AIONAS_INV_TOOLS="claude_code claude_desktop codex cursor copilot_cli vscode_copilot gemini_cli windsurf aider opencode continue antigravity"
# Tools whose files cannot decide the billing: unknown unless declared.
AIONAS_INV_ASKABLE="cursor copilot_cli vscode_copilot antigravity"

# --- small helpers ----------------------------------------------------------

# _inv_has_bin NAME: a real executable on PATH (a shell keyword never counts:
# type -P). PATH gets the usual install folders first, because a hook started
# by a desktop app has a short PATH and a tool must not look "removed" only
# because of where the session was started from.
_inv_has_bin() {
  (
    _ib_h=$(aionas_home 2>/dev/null) || _ib_h=""
    PATH="$PATH:${AIONAS_INV_EXTRA_PATH-/opt/homebrew/bin:/usr/local/bin:$_ib_h/.local/bin:$_ib_h/.npm-global/bin:$_ib_h/.bun/bin:$_ib_h/.cargo/bin:$_ib_h/.volta/bin:$_ib_h/go/bin}"
    type -P "$1" >/dev/null 2>&1 && exit 0
    if [ "$(aionas_os)" = windows ]; then
      type -P "$1.exe" >/dev/null 2>&1 && exit 0
      type -P "$1.cmd" >/dev/null 2>&1 && exit 0
    fi
    exit 1
  )
}

# _inv_exec FILE: an executable regular file.
_inv_exec() { [ -f "$1" ] && [ -x "$1" ]; }
# _inv_nonempty FILE: a regular file with content.
_inv_nonempty() { [ -f "$1" ] && [ -s "$1" ]; }

# _inv_localappdata: %LOCALAPPDATA% as a Git Bash path (Windows only).
_inv_localappdata() {
  if [ -n "${AIONAS_INV_LOCALAPPDATA:-}" ]; then printf '%s\n' "$AIONAS_INV_LOCALAPPDATA"; return 0; fi
  _la=${LOCALAPPDATA:-}
  if [ -z "$_la" ]; then printf '%s\n' "$(aionas_home)/AppData/Local"; return 0; fi
  if command -v cygpath >/dev/null 2>&1; then cygpath -u "$_la" 2>/dev/null && return 0; fi
  printf '%s\n' "$_la"
}
_inv_programfiles() {
  if [ -n "${AIONAS_INV_PROGRAMFILES:-}" ]; then printf '%s\n' "$AIONAS_INV_PROGRAMFILES"; return 0; fi
  _pf=${ProgramFiles:-}
  [ -n "$_pf" ] || return 1
  if command -v cygpath >/dev/null 2>&1; then cygpath -u "$_pf" 2>/dev/null && return 0; fi
  printf '%s\n' "$_pf"
}

# _inv_find_app NAME.app: macOS app bundle in /Applications or ~/Applications.
_inv_find_app() {
  for _fa_d in "${AIONAS_INV_APPS_DIR:-/Applications}/$1" "$(aionas_home)/Applications/$1"; do
    if [ -d "$_fa_d" ]; then printf '%s\n' "$_fa_d"; return 0; fi
  done
  return 1
}

# _inv_bundle_id APP: CFBundleIdentifier (plutil on a Mac, else a read of an
# XML property list).
_inv_bundle_id() {
  _bi_p="$1/Contents/Info.plist"
  [ -f "$_bi_p" ] || return 1
  if command -v plutil >/dev/null 2>&1; then
    plutil -extract CFBundleIdentifier raw -o - "$_bi_p" 2>/dev/null && return 0
  fi
  awk '/<key>CFBundleIdentifier<\/key>/ { f = 1; next }
       f && /<string>/ { sub(/.*<string>/, ""); sub(/<\/string>.*/, ""); print; exit }' "$_bi_p" 2>/dev/null
}

# _inv_flavor_ext FOLDER PREFIX: a VS Code extension folder "PREFIX-*" in
# ~/FOLDER/extensions.
_inv_flavor_ext() {
  for _fe_d in "$(aionas_home)/$1/extensions/$2"-*; do
    [ -d "$_fe_d" ] && return 0
  done
  return 1
}
_inv_has_ext() {
  _inv_flavor_ext .vscode "$1" || _inv_flavor_ext .vscode-insiders "$1" && return 0
  [ "$(aionas_os)" = linux ] && _inv_flavor_ext .vscode-server "$1"
}

# Linux: VS Code keeps built-in Copilot under its install folder.
_inv_linux_builtin_copilot() { # code|insiders
  _lb_r=${AIONAS_INV_LINUX_ROOT:-}
  if [ "$1" = insiders ]; then
    set -- "$_lb_r/usr/share/code-insiders" "$_lb_r/opt/visual-studio-code-insiders" "$_lb_r/snap/code-insiders/current/usr/share/code-insiders"
  else
    set -- "$_lb_r/usr/share/code" "$_lb_r/opt/visual-studio-code" "$_lb_r/snap/code/current/usr/share/code"
  fi
  for _lb_d in "$@"; do
    for _lb_e in "$_lb_d"/resources/app/extensions/copilot*; do
      [ -d "$_lb_e" ] && return 0
    done
  done
  return 1
}

# Windows: built-in Copilot under Programs\<install>[\<hash>]\resources\app\extensions\copilot.
_inv_win_builtin_copilot() { # install folder name
  _wb_roots=""
  _wb_la=$(_inv_localappdata)
  _wb_pf=$(_inv_programfiles) || _wb_pf=""
  for _wb_r in "$_wb_la/Programs/$1" ${_wb_pf:+"$_wb_pf/$1"}; do
    [ -d "$_wb_r" ] || continue
    [ -d "$_wb_r/resources/app/extensions/copilot" ] && return 0
    for _wb_b in "$_wb_r"/*/; do
      [ -d "${_wb_b}resources/app/extensions/copilot" ] && return 0
    done
  done
  return 1
}

_inv_flavor_copilot() { # vscode|insiders
  _fc_os=$(aionas_os)
  if [ "$1" = insiders ]; then _fc_dir=.vscode-insiders; _fc_app="Visual Studio Code - Insiders.app"; _fc_win="Microsoft VS Code Insiders"; _fc_lx=insiders
  else _fc_dir=.vscode; _fc_app="Visual Studio Code.app"; _fc_win="Microsoft VS Code"; _fc_lx=code; fi
  _inv_flavor_ext "$_fc_dir" github.copilot && return 0
  case "$_fc_os" in
    linux)
      _inv_linux_builtin_copilot "$_fc_lx" && return 0
      [ "$1" = vscode ] && _inv_flavor_ext .vscode-server github.copilot && return 0
      return 1 ;;
    windows) _inv_win_builtin_copilot "$_fc_win" ;;
    *)
      _fc_a=$(_inv_find_app "$_fc_app") && [ -d "$_fc_a/Contents/Resources/app/extensions/copilot" ] ;;
  esac
}

# --- presence -----------------------------------------------------------------

# _inv_present TOOL: exit 0 present, 1 absent, 2 detection failed.
_inv_present() {
  case " ${AIONAS_INV_FAIL:-} " in *" $1 "*) return 2 ;; esac
  _ip_h=$(aionas_home 2>/dev/null) || return 2
  [ -d "$_ip_h" ] && [ -r "$_ip_h" ] || return 2
  _ip_os=$(aionas_os)
  case "$_ip_os" in darwin | linux | windows) ;; *) return 2 ;; esac
  _ip_la=""
  [ "$_ip_os" = windows ] && _ip_la=$(_inv_localappdata)
  case "$1" in
    claude_code)
      _inv_has_bin claude && return 0
      if [ "$_ip_os" = windows ]; then
        _inv_nonempty "$_ip_h/.local/bin/claude.exe" && return 0
      else
        _inv_exec "$_ip_h/.claude/local/claude" && return 0
        _inv_exec "$_ip_h/.local/bin/claude" && return 0
      fi
      _inv_has_ext anthropic.claude-code
      ;;
    claude_desktop)
      case "$_ip_os" in
        linux) return 1 ;; # there is no Claude Desktop for Linux
        windows)
          _inv_nonempty "$_ip_la/AnthropicClaude/Claude.exe" && return 0
          [ -d "$_ip_la/Claude-3p" ]
          ;;
        *)
          _ip_a=$(_inv_find_app Claude.app) || return 1
          [ "$(_inv_bundle_id "$_ip_a")" = com.anthropic.claudefordesktop ]
          ;;
      esac
      ;;
    codex)
      _inv_has_bin codex && return 0
      _inv_has_ext openai.chatgpt && return 0
      case "$_ip_os" in
        windows) _inv_nonempty "${CODEX_HOME:-$_ip_h/.codex}/auth.json" ;;
        linux) return 1 ;;
        *)
          _inv_find_app Codex.app >/dev/null && return 0
          _ip_a=$(_inv_find_app ChatGPT.app) || return 1
          [ "$(_inv_bundle_id "$_ip_a")" = com.openai.codex ]
          ;;
      esac
      ;;
    cursor)
      case "$_ip_os" in
        windows)
          _inv_nonempty "$_ip_la/Programs/cursor/Cursor.exe" && return 0
          _inv_has_bin cursor ;;
        linux)
          _inv_has_bin cursor && return 0
          _ip_r=${AIONAS_INV_LINUX_ROOT:-}
          for _ip_f in "$_ip_h/Applications"/[Cc]ursor*.AppImage "$_ip_h/.local/bin"/[Cc]ursor*.AppImage "$_ip_r/opt"/[Cc]ursor*.AppImage \
            "$_ip_r/opt/cursor/cursor" "$_ip_r/opt/Cursor/cursor" "$_ip_r/usr/share/cursor/cursor"; do
            [ -f "$_ip_f" ] && return 0
          done
          [ -d "${XDG_CONFIG_HOME:-$_ip_h/.config}/Cursor" ] ;;
        *)
          _inv_find_app Cursor.app >/dev/null && return 0
          _inv_has_bin cursor ;;
      esac
      ;;
    copilot_cli) _inv_has_bin copilot ;;
    vscode_copilot) _inv_flavor_copilot vscode || _inv_flavor_copilot insiders ;;
    gemini_cli) _inv_has_bin gemini ;;
    windsurf)
      if [ "$_ip_os" = windows ]; then
        _inv_nonempty "$_ip_la/Programs/Windsurf/Windsurf.exe" && return 0
      elif [ "$_ip_os" = darwin ]; then
        _inv_find_app Windsurf.app >/dev/null && return 0
      fi
      _inv_has_bin windsurf
      ;;
    aider) _inv_has_bin aider ;;
    opencode) _inv_has_bin opencode ;;
    continue) _inv_has_bin cn || _inv_has_ext continue.continue ;;
    antigravity)
      if [ "$_ip_os" = darwin ]; then _inv_find_app Antigravity.app >/dev/null && return 0; fi
      _inv_has_bin antigravity
      ;;
    *) return 1 ;;
  esac
}

# --- billing (files only; only the closed words are printed) ------------------

# _inv_billing TOOL: print subscription|seat|api_key|gateway|unknown.
_inv_billing() {
  _ib_h=$(aionas_home) || { echo unknown; return 0; }
  case "$1" in
    claude_code)
      _ib_cfg=${CLAUDE_CONFIG_DIR:-$_ib_h/.claude}
      _ib_cj=${CLAUDE_CONFIG_DIR:+$CLAUDE_CONFIG_DIR/.claude.json}
      [ -n "$_ib_cj" ] || _ib_cj="$_ib_h/.claude.json"
      _ib_s=$(aionas_json_flatten "$_ib_cfg/settings.json" 2>/dev/null | awk -F '\t' '
        $1 == "apiKeyHelper" && $2 == "s" { hs = 1; h = $3; gsub(/\\\\/, "/", h); gsub(/\\/, "/", h)
          if (index(h, "/.aionas/agent/api-key-helper.") > 0) ours = 1 }
        $1 == "env.ANTHROPIC_BASE_URL" && $2 == "s" && $3 != "" { base = 1 }
        $1 == "env.ANTHROPIC_API_KEY" { key = 1 }
        END { print (ours && base) ? "gateway" : ((key || hs) ? "key" : "none") }')
      [ "$_ib_s" = gateway ] && { echo gateway; return 0; }
      _ib_t=$(aionas_json_flatten "$_ib_cj" 2>/dev/null | aionas_json_get oauthAccount.billingType 2>/dev/null)
      case "$_ib_t" in
        stripe_subscription) echo subscription; return 0 ;;
        enterprise | team) echo seat; return 0 ;;
      esac
      [ "$_ib_s" = key ] && { echo api_key; return 0; }
      echo unknown
      ;;
    codex)
      _ib_cd="$_ib_h/.codex"
      if [ -f "$_ib_cd/config.toml" ] &&
        tr -d '\r' <"$_ib_cd/config.toml" 2>/dev/null | grep -Eq '^model_provider[[:space:]]*=[[:space:]]*"aionas_gateway"[[:space:]]*$'; then
        echo gateway; return 0
      fi
      # Only the auth mode and whether a key field is set leave the awk.
      _ib_a=$(aionas_json_flatten "$_ib_cd/auth.json" 2>/dev/null | awk -F '\t' '
        $1 == "" && $2 == "o" { obj = 1 }
        $1 == "auth_mode" && $2 == "s" { m = $3 }
        $1 == "OPENAI_API_KEY" && $2 != "z" { k = 1 }
        END { if (!obj) print "none"; else if (m == "chatgpt") print "chatgpt"; else if (m == "apikey" || m == "api_key" || k) print "key"; else print "none" }')
      case "$_ib_a" in chatgpt) echo subscription ;; key) echo api_key ;; *) echo unknown ;; esac
      ;;
    gemini_cli)
      _ib_g=$(aionas_json_flatten "$_ib_h/.gemini/settings.json" 2>/dev/null | aionas_json_get security.auth.selectedType 2>/dev/null)
      case "$_ib_g" in
        oauth-personal) echo subscription ;;
        gemini-api-key | vertex-ai) echo api_key ;;
        *) echo unknown ;;
      esac
      ;;
    claude_desktop)
      case "$(aionas_os)" in
        darwin) _ib_r="$_ib_h/Library/Application Support/Claude-3p" ;;
        windows) _ib_r="$(_inv_localappdata)/Claude-3p" ;;
        *) echo unknown; return 0 ;;
      esac
      _ib_dm=$(aionas_json_flatten "$_ib_r/claude_desktop_config.json" 2>/dev/null | aionas_json_get deploymentMode 2>/dev/null)
      _ib_id=$(aionas_json_flatten "$_ib_r/configLibrary/_meta.json" 2>/dev/null | aionas_json_get appliedId 2>/dev/null)
      case "$_ib_id" in '' | *[!A-Za-z0-9-]*) echo unknown; return 0 ;; esac
      [ ${#_ib_id} -le 64 ] && [ "$_ib_dm" = 3p ] || { echo unknown; return 0; }
      _ib_ip=$(aionas_json_flatten "$_ib_r/configLibrary/$_ib_id.json" 2>/dev/null | aionas_json_get inferenceProvider 2>/dev/null)
      if [ "$_ib_ip" = gateway ]; then echo gateway; else echo unknown; fi
      ;;
    *) echo unknown ;;
  esac
}

# --- canonical lists ------------------------------------------------------------

_inv_mode_ok() { case "${1:-}" in subscription | seat | api_key | gateway | unknown | none) return 0 ;; esac; return 1; }

# _inv_installer_file: the install's own last answer.
_inv_installer_file() { echo "$(aionas_agent_dir)/inventory.json"; }

# _inv_canon_from_json FILE: canonical lines (TOOLS order) of an inventory
# JSON of the install's shape; nothing when it is missing or invalid.
_inv_canon_from_json() {
  [ -f "$1" ] || return 0
  _cj_rows=$(aionas_json_flatten "$1" 2>/dev/null | awk -F '\t' '
    $1 ~ /^tools\.[0-9]+\.(tool_id|present|billing_mode|source)$/ { split($1, a, "."); v[a[2], a[3]] = $3; if (a[2] + 0 > mx) mx = a[2] + 0; seen = 1 }
    END { if (seen) for (i = 0; i <= mx; i++) print v[i, "tool_id"] "|" v[i, "present"] "|" v[i, "billing_mode"] "|" v[i, "source"] }') || return 0
  for _cj_t in $AIONAS_INV_TOOLS; do
    _cj_l=$(printf '%s\n' "$_cj_rows" | awk -F '|' -v t="$_cj_t" '$1 == t { print; exit }')
    [ -n "$_cj_l" ] || continue
    _cj_p=$(printf '%s' "$_cj_l" | awk -F '|' '{ print $2 }')
    _cj_m=$(printf '%s' "$_cj_l" | awk -F '|' '{ print $3 }')
    _cj_s=$(printf '%s' "$_cj_l" | awk -F '|' '{ print $4 }')
    case "$_cj_p" in true | false) ;; *) continue ;; esac
    _inv_mode_ok "$_cj_m" || continue
    case "$_cj_s" in measured | declared) ;; *) continue ;; esac
    printf '%s\n' "$_cj_l"
  done
}

# _inv_line_of TOOL CANON: the tool's line in a canonical text.
_inv_line_of() { printf '%s\n' "$2" | awk -F '|' -v t="$1" '$1 == t { print; exit }'; }

# _inv_hash CANON: a checksum of the canonical text (cksum is POSIX).
_inv_hash() { printf '%s\n' "$1" | cksum | awk '{ print $1 "-" $2 }'; }

# aionas_inventory_detect: print the canonical lines of this computer now
# (TOOLS order, Claude Desktop left out on Linux). Exit 2, printing nothing,
# when any tool's detection failed: a partial list is never a complete one.
# Reads $_IV_PREV (the previous canonical text) for declared answers only
# through aionas_inventory_build.
aionas_inventory_detect() {
  _id_out=""
  for _id_t in $AIONAS_INV_TOOLS; do
    [ "$_id_t" = claude_desktop ] && [ "$(aionas_os)" = linux ] && continue
    _inv_present "$_id_t"
    case $? in
      0) _id_out="${_id_out}${_id_t}|true
" ;;
      1) _id_out="${_id_out}${_id_t}|false
" ;;
      *) return 2 ;;
    esac
  done
  printf '%s' "$_id_out"
}

# aionas_inventory_build DETECTED INSTALLER_CANON LAST_CANON ABSENT_FILE STREAK_OUT:
# canonical lines for the body. Billing is measured; an askable tool that is
# present is "unknown" unless the install recorded a declared answer (read
# from its inventory.json, else from what this plugin sent last). A tool seen
# present before and not found now keeps its previous line until it was not
# found on a second run (a short PATH must not look like an uninstall); the
# streak is kept in ABSENT_FILE (tool names only); the new one is written to STREAK_OUT.
aionas_inventory_build() {
  _bd_det=$1 _bd_inst=$2 _bd_last=$3 _bd_abs=$4
  _bd_prev=${_bd_last:-$_bd_inst}
  _bd_streak=$(cat "$_bd_abs" 2>/dev/null)
  _bd_nstreak=""
  _bd_out=""
  for _bd_t in $AIONAS_INV_TOOLS; do
    _bd_l=$(printf '%s' "$_bd_det" | awk -F '|' -v t="$_bd_t" '$1 == t { print $2; exit }')
    [ -n "$_bd_l" ] || continue
    _bd_pl=$(_inv_line_of "$_bd_t" "$_bd_prev")
    if [ "$_bd_l" = true ]; then
      _bd_src=measured
      case " $AIONAS_INV_ASKABLE " in
        *" $_bd_t "*)
          _bd_dl=$(_inv_line_of "$_bd_t" "$_bd_inst")
          case "$_bd_dl" in *'|true|'*'|declared') ;; *) _bd_dl=$(_inv_line_of "$_bd_t" "$_bd_last"); case "$_bd_dl" in *'|true|'*'|declared') ;; *) _bd_dl="" ;; esac ;; esac
          if [ -n "$_bd_dl" ]; then
            _bd_mode=$(printf '%s' "$_bd_dl" | awk -F '|' '{ print $3 }'); _bd_src=declared
          else
            _bd_mode=unknown
          fi ;;
        *) _bd_mode=$(_inv_billing "$_bd_t") ;;
      esac
      _inv_mode_ok "$_bd_mode" || _bd_mode=unknown
      _bd_out="${_bd_out}${_bd_t}|true|${_bd_mode}|${_bd_src}
"
    else
      case "$_bd_pl" in
        *'|true|'*)
          case " $_bd_streak " in
            *" $_bd_t "*) _bd_out="${_bd_out}${_bd_t}|false|none|measured
" ;; # second run in a row: really gone
            *) _bd_out="${_bd_out}${_bd_pl}
"; _bd_nstreak="$_bd_nstreak $_bd_t" ;;
          esac ;;
        *) _bd_out="${_bd_out}${_bd_t}|false|none|measured
" ;;
      esac
    fi
  done
  printf '%s' "$_bd_out"
  printf '%s\n' "${_bd_nstreak# }" >"$5" 2>/dev/null
}

# aionas_inventory_body CANON [COLLECTOR_VERSION]: the POST body, the
# install's shape: {"tools":[...],"collector_version"?}.
aionas_inventory_body() {
  printf '{"tools":['
  _bb_first=1
  printf '%s\n' "$1" | while IFS='|' read -r _bb_t _bb_p _bb_m _bb_s; do
    [ -n "$_bb_t" ] || continue
    [ "$_bb_first" = 1 ] || printf ','
    _bb_first=0
    _bb_is=true
    [ "$_bb_s" = declared ] && _bb_is=false
    printf '{"tool_id":"%s","present":%s,"billing_mode":"%s","source":"%s","isMeasurement":%s}' "$_bb_t" "$_bb_p" "$_bb_m" "$_bb_s" "$_bb_is"
  done
  printf ']'
  if printf '%s\n' "${2:-}" | LC_ALL=C grep -Eq '^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$'; then
    printf ',"collector_version":"%s"' "$2"
  fi
  printf '}\n'
}
