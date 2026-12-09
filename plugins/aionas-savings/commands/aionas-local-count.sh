#!/usr/bin/env bash
# aionas-savings command: add to a local-only counter (0.8.2). The mod
# (hooks/usage.tsx) runs it by argument vector when a usage post failed or had
# no bash. The name is from a closed list; the number stays in
# savings/counters/NAME on this computer (aionas_local_count) and is never
# sent. Prints nothing, exits 0 (2 for a name outside the list).
set -u
. "$(dirname "$0")/../lib/aionas.sh" 2>/dev/null || exit 0
case "${1:-}" in usage_post_failed | usage_post_no_bash) ;; *) exit 2 ;; esac
n=${2:-1}
aionas_is_uint "$n" || n=1
[ "$n" -le 100 ] || n=100
while [ "$n" -gt 0 ]; do
  aionas_local_count "$1"
  n=$((n - 1))
done
exit 0
