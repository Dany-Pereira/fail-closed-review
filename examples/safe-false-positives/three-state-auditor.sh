#!/usr/bin/env bash
# Synthetic example for fail-closed-review: three-state CI security audit step.
# Usage: three-state-auditor.sh <scanner-executable>
#
# Scanner contract:
#   exit 0 = no findings, exit 1 = findings, any other code = scanner broken.
#   The last line of stdout must be: SCAN_COMPLETE scanned=<N> skipped=<M>
#
# Exit codes of this script:
#   0   CLEAN     completed, scanned > 0, skipped = 0, no findings
#   1   FINDINGS  completed and reported findings
#   10  PARTIAL   completed, but part of the scope was skipped
#   20  FAILED    crashed, killed, no valid completion marker on the last line,
#                 or scanned nothing
# Negative tests: tests/three-state-auditor.test.sh
set -u

scanner="${1:?usage: three-state-auditor.sh <scanner-executable>}"
workdir="$(mktemp -d)"
trap 'rm -r -- "$workdir"' EXIT
out="$workdir/out.txt"
err="$workdir/err.txt"

"$scanner" > "$out" 2> "$err"
code=$?

fail() {
  echo "state=FAILED reason=$1"
  head -n 5 "$err" >&2
  exit 20
}

if [ "$code" -ne 0 ] && [ "$code" -ne 1 ]; then
  fail "scanner_exit_$code"
fi

# Only the last line counts, so a marker echoed from scanned content
# in the middle of the output cannot fake completion.
last="$(tail -n 1 "$out")"
marker='^SCAN_COMPLETE scanned=([0-9]{1,9}) skipped=([0-9]{1,9})$'
if ! [[ "$last" =~ $marker ]]; then
  fail "no_completion_marker"
fi
scanned=$((10#${BASH_REMATCH[1]}))
skipped=$((10#${BASH_REMATCH[2]}))

if [ "$scanned" -eq 0 ]; then
  fail "scanned_zero_items"
fi

findings="no"
[ "$code" -eq 1 ] && findings="yes"

if [ "$skipped" -gt 0 ]; then
  echo "state=PARTIAL scanned=$scanned skipped=$skipped findings=$findings"
  exit 10
fi

if [ "$findings" = "yes" ]; then
  echo "state=FINDINGS scanned=$scanned"
  sed '$d' "$out"
  exit 1
fi

echo "state=CLEAN scanned=$scanned skipped=0"
exit 0
