# aionas-savings: release notes from a CHANGELOG.md (wave 34, lane P1a;
# AIO-1150 What's new card, AIO-1146 update marker). Sourced by lib/update.sh.
# POSIX sh; also bash 3.2 and Git Bash. Local files only: no network, and the
# text is the plugin's own release notes (never anything of the person).

# aionas_changelog_section FILE VERSION: the notes of VERSION in FILE as
# "item<TAB>text" / "he<TAB>text" lines (lib/changelog.awk has the format).
# Exit 1 when FILE is missing, VERSION is not a version, or it has no notes.
aionas_changelog_section() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  printf '%s\n' "$2" | LC_ALL=C grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-+][A-Za-z0-9.-]{1,24})?$' || return 1
  LC_ALL=C awk -v want="$2" -f "$AIONAS_LIB/changelog.awk" "$1" 2>/dev/null
}
