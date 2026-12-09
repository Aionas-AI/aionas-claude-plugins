#!/usr/bin/env bash
# commands/aionas-panel.sh: the side panel's facts and bookkeeping (AIO-1150
# panel half, AIO-1147 plugin half). Numbers, names and versions only; the
# recommendations only while the gateway lists savings_insights; no network
# while the panel draws. Also: hooks/panel-strings.ts has every key in both
# languages (W34-10).
. "$(dirname "$0")/../lib/harness.sh"
FIX="$T_REPO/tests/fixtures"
T0=1796724000 # 2026-12-08T10:00:00Z
PANEL="$T_PLUGIN/commands/aionas-panel.sh"

policy() {
  t_enroll
  export AIONAS_NOW=${AIONAS_NOW:-$T0} FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$1"
  t_rc 0 aionas_policy_sync
  unset FAKE_CURL_BODY
  FAKE_CURL_LOG=$(mktemp -d "$T_ROOT/curl.XXXXXX"); export FAKE_CURL_LOG
}

cache_insights() { # FIXTURE: what the hourly fetch would have cached
  local d; d=$(aionas_savings_dir)
  cp "$1" "$d/insights.json"
  printf '%s\ten\n' "$T0" >"$d/insights.meta"
}

facts() { AIONAS_SESSION_ID=sess-1 bash "$PANEL" "$@"; }
line() { printf '%s\n' "$1" | awk -F '\t' -v k="$2" '$1 == k { print; exit }'; }

test_facts_lines_on_a_wave_34_gateway() {
  policy "$FIX/policy-w34.json"
  cache_insights "$FIX/insights-3.json"
  local out; out=$(facts)
  t_eq 0 $?
  t_contains "$out" "clock	$T0	"
  t_eq "plugin	0.8.3" "$(line "$out" plugin)"
  t_eq "claude_code	-" "$(line "$out" claude_code)" "self-check not run: unknown"
  t_eq "me	Test Person	Test Org	member	-	test-mbp" "$(line "$out" me)"
  t_contains "$out" "method	handoff	on	1	1	0	0	0	0"
  t_contains "$out" "method	effort_default	off	0"
  t_eq "synced	$T0" "$(line "$out" synced)"
  t_eq "gateway_host	gw.example.test" "$(line "$out" gateway_host)"
  t_eq "lang	en" "$(line "$out" lang)"
  t_eq "update	-" "$(line "$out" update)"
  t_contains "$out" "cap	support_note	1"
  t_contains "$out" "cap	savings_insights	1"
  t_eq "suppress	-" "$(line "$out" suppress)"
  local ins; ins=$(line "$out" insights)
  t_contains "$ins" '"id": "compact_earlier"'
  t_eq 1 "$(printf '%s\n' "$out" | grep -c '^insights	')" "the answer on one line"
  t_eq 0 "$(t_calls)" "no network while the panel reads its facts"
}

test_old_gateway_lists_no_capability_and_no_cards() {
  policy "$FIX/policy.json"
  cache_insights "$FIX/insights-3.json" # a cache left from before
  local out; out=$(facts)
  t_contains "$out" "cap	support_note	0"
  t_contains "$out" "cap	savings_insights	0"
  t_eq 0 "$(printf '%s\n' "$out" | grep -c '^insights	')" "no cards from an old gateway"
  t_eq 0 "$(t_calls)"
}

test_not_enrolled_prints_nothing() {
  t_unenroll
  local out; out=$(facts)
  t_eq 0 $?
  t_eq "" "$out"
}

test_versions_from_the_self_check_and_the_update_marker() {
  policy "$FIX/policy-w34.json"
  local d; d=$(aionas_savings_dir)
  mkdir -p "$d/update"
  printf '2.1.330\n' >"$d/update/claude_version"
  printf '0.8.4\n' >"$d/update/latest"
  local out; out=$(facts)
  t_eq "claude_code	2.1.330" "$(line "$out" claude_code)"
  t_eq "update	0.8.4" "$(line "$out" update)"
  printf '0.8.3\n' >"$d/update/latest"
  t_eq "update	-" "$(line "$(facts)" update)" "the installed version is no update"
  printf 'rm -rf /\n' >"$d/update/latest"
  t_eq "update	-" "$(line "$(facts)" update)" "not a version: nothing"
}

test_bookkeeping_feeds_suppress() {
  policy "$FIX/policy-w34.json"
  t_rc 0 facts dismiss unused_tools
  t_rc 0 facts acted opus_subagents
  t_rc 0 facts shown compact_earlier cold_resume
  t_rc 2 facts dismiss 'Not An Id'
  t_rc 2 facts acted
  t_eq "suppress	unused_tools,opus_subagents" "$(line "$(facts)" suppress)"
}

test_a_suppressed_card_is_still_cached_but_listed_for_the_panel() {
  policy "$FIX/policy-w34.json"
  cache_insights "$FIX/insights-3.json"
  facts dismiss compact_earlier
  local out; out=$(facts)
  t_eq "suppress	compact_earlier" "$(line "$out" suppress)"
  t_contains "$(line "$out" insights)" compact_earlier "the panel filters it out (tests/panel.test.tsx)"
}

test_lang_switch_stores_and_fetches_in_that_language() {
  policy "$FIX/policy-w34.json"
  cache_insights "$FIX/insights-3.json"
  export FAKE_CURL_STATUS=200 FAKE_CURL_BODY="$FIX/insights-3-he.json"
  t_rc 0 facts lang he
  t_eq "lang	he" "$(line "$(facts)" lang)"
  t_eq 1 "$(t_calls)"
  t_contains "$(t_call 1 url)" "/enroll/v1/savings/insights?lang=he"
  t_contains "$(line "$(facts)" insights)" '"lang": "he"'
  t_rc 0 facts lang he
  t_eq 1 "$(t_calls)" "same language again: no new fetch within the hour"
  t_rc 2 facts lang fr
}

test_lang_switch_on_an_old_gateway_makes_no_call() {
  policy "$FIX/policy.json"
  t_rc 0 facts lang he
  t_eq 0 "$(t_calls)"
  t_eq "lang	he" "$(line "$(facts)" lang)"
}

test_whats_new_items_from_the_changelog_lib_when_present() {
  policy "$FIX/policy-w34.json"
  local lib; lib=$(mktemp -d "$T_ROOT/lib.XXXXXX")
  cp -p "$T_PLUGIN"/lib/* "$lib/"
  cat >"$lib/changelog.sh" <<'EOF'
aionas_changelog_items() {
  [ "$1" = 0.8.3 ] || return 1
  printf '%s\n' 'A new look for the band.' '	tab and control' ''
}
EOF
  local out; out=$(AIONAS_LIB=$lib facts)
  t_contains "$out" "whatsnew	A new look for the band."
  t_contains "$out" "whatsnew	tab and control"
  t_eq 2 "$(printf '%s\n' "$out" | grep -c '^whatsnew	')"
  t_lacks "$(facts)" "whatsnew" "no lib: no items (the panel's one-line text)"
}

test_usage_error() {
  t_rc 2 facts nope
}

test_panel_strings_have_every_key_in_both_languages() {
  local f="$T_PLUGIN/hooks/panel-strings.ts" en he
  en=$(awk '/^export const EN = \{/ { on = 1; next } on && /^\}/ { exit } on && /^  [a-zA-Z_]+: / { sub(/^  /, ""); sub(/:.*/, ""); print }' "$f" | sort)
  he=$(awk '/^export const HE: Strings = \{/ { on = 1; next } on && /^\}/ { exit } on && /^  [a-zA-Z_]+: / { sub(/^  /, ""); sub(/:.*/, ""); print }' "$f" | sort)
  [ -n "$en" ] || t_fail "no EN keys read"
  t_eq "$en" "$he" "the same keys in EN and HE"
  t_eq 0 "$(printf '%s\n' "$en" | uniq -d | wc -l | tr -d ' ')" "no key twice"
}

test_panel_module_never_reads_files_or_the_network() {
  local src; src=$(grep -v '^[[:space:]]*//' "$T_PLUGIN/hooks/panel.tsx" "$T_PLUGIN/hooks/ask.ts" "$T_PLUGIN/hooks/panel-strings.ts")
  t_lacks "$src" '$.fs'
  t_lacks "$src" '$.http'
  t_lacks "$src" 'session.messages'
  t_lacks "$src" '$.store'
}

# AIO-1169: one "prompt" line per section the gateway serves (ids and
# versions only), only with savings_prompts and a gateway.
test_prompt_lines_with_savings_prompts() {
  policy "$FIX/policy-prompts.json"
  local out; out=$(facts)
  t_contains "$out" "cap	savings_prompts	1"
  t_eq "$(printf 'prompt\tstart_context\tstart_context.analyze\t3\nprompt\tmethods\tmethods.optimize\t2')" "$(printf '%s\n' "$out" | grep '^prompt	')"
  t_eq 0 "$(t_calls)" "no network while the panel reads its facts"
}

test_no_prompt_lines_without_the_capability() {
  policy "$FIX/policy-w34.json"
  local out; out=$(facts)
  t_contains "$out" "cap	savings_prompts	0"
  t_eq 0 "$(printf '%s\n' "$out" | grep -c '^prompt	')"
}

test_no_prompt_lines_without_a_gateway() {
  policy "$FIX/policy-prompts.json"
  rm -f "$HOME/.aionas/agent/enrollment.json"
  t_eq 0 "$(facts | grep -c '^prompt	')"
}

t_main "$@"
