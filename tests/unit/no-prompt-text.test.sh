#!/usr/bin/env bash
# No prompt text in this repository (AIO-1169, Tal 2026-12-08): every "how to
# act" prompt lives in the gateway's savings catalog and reaches the plugin
# only in the answer to POST /enroll/v1/savings/prompts/{id}/use. The plugin
# has no built-in or fallback prompt, and the tests use fake text from a fake
# gateway.
#
# The check works on hashes, so this file holds no prompt text either:
# PROMPT_HASHES are tests/lib/sentence-hash.awk hashes of each sentence of the
# start-of-chat context analysis (the first catalog prompt, as written in the
# design reference). A copy of any of those sentences anywhere in the repo,
# in any case, spacing or quoting, fails the test. CANARY is the hash of a
# made-up sentence, so the test proves the check finds a planted copy.
. "$(dirname "$0")/../lib/harness.sh"

PROMPT_HASHES="2453034442 601858348 2998013435 630726055 800571309 2767678666 3461118239 88531799 3384814702 4240911670"
CANARY_TEXT="Zebra canary sentence for the prompt text check, never a real prompt"

# repo_hashes ROOT: "<hash> <file>" for every sentence of every text file.
repo_hashes() {
  local root=$1
  {
    if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$root" ls-files -co --exclude-standard | sed "s|^|$root/|"
    else
      find "$root" -type f ! -path '*/.git/*'
    fi
  } | while IFS= read -r f; do [ -f "$f" ] && printf '%s\0' "$f"; done |
    xargs -0 grep -Il . 2>/dev/null | tr '\n' '\0' |
    LC_ALL=C xargs -0 awk -f "$T_REPO/tests/lib/sentence-hash.awk"
}

# hits ROOT HASHES...: the files holding a sentence with one of HASHES.
hits() {
  local root=$1; shift
  repo_hashes "$root" | awk -v want="$*" 'BEGIN { n = split(want, w, " "); for (i = 1; i <= n; i++) h[w[i]] = 1 } ($1 in h) { print $2 }' | sort -u
}

canary_hash() { printf '%s\n' "$CANARY_TEXT" | LC_ALL=C awk -f "$T_REPO/tests/lib/sentence-hash.awk" | awk '{ print $1; exit }'; }

test_no_known_prompt_sentence_anywhere_in_the_repo() {
  local h; h=$(hits "$T_REPO" $PROMPT_HASHES)
  [ -z "$h" ] || t_fail "prompt text found in: $h (prompts live only in the gateway's savings catalog)"
}

test_the_check_finds_a_planted_copy_in_any_quoting() {
  local r; r=$(mktemp -d "$T_ROOT/plant.XXXXXX")
  cp -R "$T_REPO/plugins" "$r/plugins"
  printf "const p = ['%s.', 'x']\n" "$(printf '%s' "$CANARY_TEXT" | tr 'a-z' 'A-Z')" >>"$r/plugins/aionas-savings/hooks/panel-strings.ts"
  t_contains "$(hits "$r" "$(canary_hash)" $PROMPT_HASHES)" "plugins/aionas-savings/hooks/panel-strings.ts"
  local r2; r2=$(mktemp -d "$T_ROOT/plant.XXXXXX")
  printf 'text: |\n  %s\\nnext line\n' "$CANARY_TEXT" >"$r2/catalog.yaml"
  t_contains "$(hits "$r2" "$(canary_hash)")" catalog.yaml
}

test_the_fake_gateway_text_is_only_in_tests() {
  local f
  f=$(grep -rl 'FAKE-GATEWAY-TEXT' "$T_REPO/plugins" 2>/dev/null | grep -v '/tests/' || true)
  [ -z "$f" ] || t_fail "the tests' fake prompt text in a shipped file: $f"
}

test_the_plugin_has_no_prompt_map() {
  local src
  src=$(grep -rv '^[[:space:]]*\(#\|//\)' "$T_PLUGIN/hooks" "$T_PLUGIN/commands" "$T_PLUGIN/lib" 2>/dev/null)
  t_lacks "$src" "contextPrompt" "a prompt of the plugin's own"
  # the only text the Optimize actions open is the gateway's answer
  t_eq 1 "$(grep -c 'claude://code/new?q=${encodeURIComponent(text)}' "$T_PLUGIN/hooks/panel.tsx")"
  t_eq 1 "$(grep -c '\$\.prompt\.fill({ text })' "$T_PLUGIN/hooks/panel.tsx")"
}

t_main "$@"
