#!/usr/bin/env bash
# lib/changelog.sh + lib/changelog.awk: one release's notes from a
# CHANGELOG.md, for the band's What's new card (AIO-1150) and the update
# marker's release notes (AIO-1146). Wave 34, lane P1a.
. "$(dirname "$0")/../lib/harness.sh"
. "$T_PLUGIN/lib/changelog.sh"
FIX="$T_REPO/tests/fixtures/changelog-w34.md"
TAB=$(printf '\t')

test_the_section_of_a_version_gives_its_items_and_hebrew_block() {
  local out; out=$(aionas_changelog_section "$FIX" 0.8.0)
  t_eq 0 $?
  t_eq "$(printf 'item\tA calmer band with a side panel\nitem\tUpdates wait for you\nitem\tA plain bullet without a bold lead\nhe\tפס רגוע עם פאנל צדדי')" "$out"
}

test_no_bleed_from_the_next_section_and_no_continuation_lines() {
  local out; out=$(aionas_changelog_section "$FIX" 0.7.0)
  t_eq "$(printf 'item\tThe older release'"'"'s item')" "$out"
  t_lacks "$(aionas_changelog_section "$FIX" 0.8.0)" 'continuation'
  t_lacks "$(aionas_changelog_section "$FIX" 0.8.0)" 'older'
}

test_a_missing_section_file_or_bad_version_prints_nothing_and_fails() {
  local out
  out=$(aionas_changelog_section "$FIX" 0.9.0); t_eq 1 $?; t_eq "" "$out"
  out=$(aionas_changelog_section "$FIX" '0.8.0;x'); t_eq 1 $?; t_eq "" "$out"
  out=$(aionas_changelog_section "$FIX" '.*'); t_eq 1 $?; t_eq "" "$out"
  out=$(aionas_changelog_section "$T_ROOT/none.md" 0.8.0); t_eq 1 $?; t_eq "" "$out"
}

test_markup_and_control_characters_are_dropped_and_items_cut_at_140_characters() {
  local f; f=$(mktemp "$T_ROOT/cl.XXXXXX")
  local long; long=$(printf 'א%.0s' $(seq 1 200))
  printf '## 1.2.3 (2026-12-01)\n\n- **Bold `code`\tand a tab**: rest\n- **%s**\n' "$long" >"$f"
  local out; out=$(aionas_changelog_section "$f" 1.2.3)
  t_eq "$(printf 'item\tBold code and a tab')" "$(printf '%s\n' "$out" | sed -n 1p)"
  local heb; heb=$(printf '%s\n' "$out" | sed -n 2p | cut -f2)
  t_eq 140 "$(printf '%s' "$heb" | LC_ALL=C awk '{ n = gsub(/\327\220/, ""); print n }')"
  t_eq 280 "$(printf '%s' "$heb" | LC_ALL=C wc -c | tr -d ' ')"
}

test_at_most_8_items() {
  local f; f=$(mktemp "$T_ROOT/cl.XXXXXX")
  { printf '## 2.0.0 (2026-12-01)\n'; for i in $(seq 1 12); do printf -- '- **Item %s**\n' "$i"; done; } >"$f"
  t_eq 8 "$(aionas_changelog_section "$f" 2.0.0 | grep -c "^item$TAB")"
}

test_a_version_line_must_be_the_whole_heading() {
  local f; f=$(mktemp "$T_ROOT/cl.XXXXXX")
  printf '## 0.8.0-notes about it\n\n- **No**\n\n## 0.8.0 (2026-12-08)\n\n- **Yes**\n' >"$f"
  t_eq "$(printf 'item\tYes')" "$(aionas_changelog_section "$f" 0.8.0)"
}

test_the_real_changelog_parses_in_the_same_format() {
  local out; out=$(aionas_changelog_section "$T_PLUGIN/CHANGELOG.md" 0.7.0)
  t_eq 0 $?
  t_eq "$(printf 'item\tSavings per request are recorded again in Claude Desktop')" "$(printf '%s\n' "$out" | sed -n 1p)"
  t_eq 8 "$(printf '%s\n' "$out" | grep -c "^item$TAB")"
}

t_main "$@"
