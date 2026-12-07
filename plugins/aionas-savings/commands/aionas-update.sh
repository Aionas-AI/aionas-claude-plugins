#!/usr/bin/env bash
# aionas-savings command: the band's Update button (wave 34, lane P1a;
# AIO-1146). The mod runs it by argument vector (no shell) through its own
# run(), with no new mod API.
#
#   aionas-update.sh
#       Updates the plugin with the running Claude Code (lib/update.sh,
#       aionas_update_now): re-checks the binary the self-check found, then
#       `plugin marketplace update aionas` and `plugin update
#       aionas-savings@aionas`, one at a time, at most 120 s in all. Prints one
#       line for the person. Exit 0 when the newer version is installed (a
#       restart applies it), 1 otherwise (this version keeps working).
#   aionas-update.sh --notes running|latest
#       The release notes the band shows: "version <v>", then "item <text>"
#       (and "he <text>") lines from CHANGELOG.md: the running version's for
#       What's new, the newer version's (the local marketplace copy) for the
#       update marker. Local files only.
#
# Never writes settings.json, the marketplace's source, ref or autoUpdate
# (W34-8). Sends nothing itself: the only request is Claude Code's own git
# fetch of the public marketplace, in a clean environment.
set -u
. "$(dirname "$0")/../lib/aionas.sh" || exit 1
. "$AIONAS_LIB/update.sh" || exit 1

case "${1:-}" in
  --notes)
    aionas_update_notes "${2:-}"
    exit 0
    ;;
  '')
    aionas_update_now
    exit $?
    ;;
esac
echo "Usage: aionas-update.sh [--notes running|latest]"
exit 2
