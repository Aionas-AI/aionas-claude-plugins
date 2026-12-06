#!/usr/bin/env bash
# The aionas mod's privacy gate (wave-24 mod spec §7, W24-4), checkable:
# `claude plugin validate` must list module calls within ALLOWED_CALLS and env
# reads within ALLOWED_ENV; any $.http.fetch or $.session.messages fails.
# The gate's own logic always runs (against recorded reports); the real
# report runs when AIONAS_CC_BIN names the claude binary (or a command such
# as "npx -y @anthropic-ai/claude-code@2.1.330"), in a temporary
# CLAUDE_CONFIG_DIR.
#
# gate(proposed) for 0.8.0 (W34-14; Tal ratifies before any merge to main):
# allows exactly five more metadata reads, and nothing else:
#   $.state.get $.state.set  the mod's own atoms (types/index.d.ts: a seen
#                            version, the panel language, cooldowns, a draft)
#   $.clock.now              the time
#   $.ui.open                opening the side panel
#   $.model.complete         "Ask", on the person's own connection, with only
#                            the panel's own numbers in the prompt (AIO-1150)
#   $.session.usage          context size and the rate-limit windows (AIO-1134)
# Still refused: $.http.*, $.session.messages, $.session.append, $.fs.*,
# $.process.hookEnv, $.ui.log. The gate now reads EVERY module's report line
# and scans EVERY hooks/*.tsx and hooks/*.ts file, not only mod.tsx/band.tsx.
# No content check is loosened.
. "$(dirname "$0")/../lib/harness.sh"

ALLOWED_CALLS='$.command.register $.command.run $.session.id $.env.get $.env.set $.process.run $.clock.every $.ui.resolve $.ui.invalidate $.ui.toast $.clock.after $.clock.sleep $.prompt.fill $.session.cwd $.session.surfaces $.settings.read $.ui.copy $.state.get $.state.set $.clock.now $.ui.open $.model.complete $.session.usage'
ALLOWED_ENV='CLAUDE_CODE_GIT_BASH_PATH CLAUDE_CODE_EXTRA_BODY ANTHROPIC_BASE_URL CLAUDE_CODE_EFFORT_LEVEL CLAUDE_CODE_SUBAGENT_MODEL AIONAS_SUBAGENT_MODEL_BASE OS ProgramFiles ProgramFiles(x86) LOCALAPPDATA'

# gate REPORT_JSON: exit 0 when the report's module calls and env reads are
# within the allowed sets; prints each offender.
gate() {
  local flat calls envs bad=0 x
  flat=$(aionas_json_flatten "$1") || { echo "not a validate report"; return 1; }
  # every module's lines: "./<module>.tsx calls: ..." / "./<module>.ts env reads: ..."
  calls=$(printf '%s\n' "$flat" | awk -F '\t' '$1 ~ /^contents\.[0-9]+\.notes\.[0-9]+$/ && $3 ~ /^\.\/[^ ]+\.tsx? calls: / { sub(/^\.\/[^ ]+\.tsx? calls: /, "", $3); print $3 }')
  envs=$(printf '%s\n' "$flat" | awk -F '\t' '$1 ~ /^contents\.[0-9]+\.notes\.[0-9]+$/ && $3 ~ /^\.\/[^ ]+\.tsx? env reads: / { sub(/^\.\/[^ ]+\.tsx? env reads: /, "", $3); print $3 }')
  [ -n "$calls" ] || { echo "no calls line: the module was not read"; return 1; }
  for x in $(printf '%s\n' "$calls" | sed 's/ ([^)]*)//g; s/,/ /g'); do
    case " $ALLOWED_CALLS " in *" $x "*) ;; *) echo "call not allowed: $x"; bad=1 ;; esac
  done
  for x in $(printf '%s\n' "$envs" | sed 's/,/ /g'); do
    case " $ALLOWED_ENV " in *" $x "*) ;; *) echo "env read not allowed: $x"; bad=1 ;; esac
  done
  return $bad
}

report() { # CALLS ENV_READS -> a validate --json report as 2.1.299 writes it
  local f; f=$(mktemp "$T_ROOT/report.XXXXXX")
  printf '{"success":true,"contents":[{"type":"hooks","notes":["./mod.tsx hooks: session.start","./mod.tsx calls: %s","./mod.tsx env reads: %s"]}]}' "$1" "$2" >"$f"
  echo "$f"
}

test_gate_passes_the_allowed_set() {
  t_ok gate "$(report '$.clock.every, $.command.register, $.command.run (via compactNow), $.env.get, $.env.set, $.process.run (via run), $.session.id, $.ui.invalidate, $.ui.resolve (via drawBand), $.ui.toast (via press)' 'ANTHROPIC_BASE_URL, CLAUDE_CODE_EXTRA_BODY, CLAUDE_CODE_GIT_BASH_PATH')" >/dev/null
}

test_gate_fails_http_fetch_session_messages_fs_hookenv_and_log() {
  local out x
  out=$(gate "$(report '$.command.register, $.http.fetch (via send)' 'CLAUDE_CODE_GIT_BASH_PATH')")
  t_eq 1 $?
  t_contains "$out" 'call not allowed: $.http.fetch'
  for x in '$.session.messages' '$.session.append' '$.fs.read' '$.fs.write' '$.process.hookEnv' '$.ui.log' '$.http.request'; do
    t_not gate "$(report "$x" '')" >/dev/null
  done
}

# gate(proposed) for 0.8.0 (W34-14): exactly these five more metadata reads.
test_gate_allows_the_0_8_0_metadata_reads() {
  t_ok gate "$(report '$.state.get (via seenVersion), $.state.set, $.clock.now, $.ui.open (via openPanel), $.model.complete (via ask), $.session.usage (via readWindows), $.ui.resolve' 'OS')" >/dev/null
}

# A second module's report line is read too: an imported panel or usage
# module cannot carry a refused call past the gate.
test_gate_reads_every_module_line() {
  local f; f=$(mktemp "$T_ROOT/report.XXXXXX")
  printf '{"success":true,"contents":[{"type":"hooks","notes":["./mod.tsx calls: $.session.id","./hooks/panel.tsx calls: $.http.fetch (via send)","./shared.ts env reads: ANTHROPIC_API_KEY"]}]}' >"$f"
  local out; out=$(gate "$f")
  t_eq 1 $?
  t_contains "$out" 'call not allowed: $.http.fetch'
  t_contains "$out" 'env read not allowed: ANTHROPIC_API_KEY'
}

test_gate_fails_other_env_reads() {
  local out; out=$(gate "$(report '$.env.get' 'ANTHROPIC_API_KEY, CLAUDE_CODE_GIT_BASH_PATH')")
  t_eq 1 $?
  t_contains "$out" "env read not allowed: ANTHROPIC_API_KEY"
}

test_band_source_never_names_content_or_credential_paths() {
  # Code lines only (comments say what the module never does), of EVERY
  # module file of the mod: hooks/*.tsx and hooks/*.ts.
  local f n=0
  for f in "$T_PLUGIN"/hooks/*.tsx "$T_PLUGIN"/hooks/*.ts; do [ -f "$f" ] && n=$((n + 1)); done
  [ "$n" -ge 2 ] || t_fail "no module files found"
  local src; src=$(cat "$T_PLUGIN"/hooks/*.tsx "$T_PLUGIN"/hooks/*.ts 2>/dev/null | grep -v '^[[:space:]]*//')
  t_lacks "$src" '$.http'
  t_lacks "$src" 'session.messages'
  t_lacks "$src" 'session.append'
  t_lacks "$src" '$.fs.'
  t_lacks "$src" '.claude/projects'
  t_lacks "$src" 'credential'
  t_lacks "$src" 'import('
  t_lacks "$src" 'hookEnv'
  t_lacks "$src" '$.ui.log'
}

test_real_validate_report_on_the_pinned_claude_code() {
  [ -n "${AIONAS_CC_BIN:-}" ] || { echo "    (skipped: set AIONAS_CC_BIN)"; return 0; }
  local cfg out f
  cfg=$(mktemp -d "$T_ROOT/cc.XXXXXX")
  f=$(mktemp "$T_ROOT/validate.XXXXXX")
  # shellcheck disable=SC2086
  CLAUDE_CONFIG_DIR=$cfg $AIONAS_CC_BIN plugin validate --json "$T_PLUGIN" >"$f" 2>/dev/null
  t_eq 0 $? "claude plugin validate passes"
  out=$(gate "$f")
  t_eq 0 $? "privacy gate: $out"
  t_contains "$(cat "$f")" "session.measure"
  t_contains "$(cat "$f")" "ui.render{component=AbovePrompt}"
}

t_main "$@"
