#!/usr/bin/env bash
# Synthetic example for fail-closed-review: CI security audit step.
# Usage: ci-false-clean.sh <scanner-executable>
# The scanner prints one finding per line.
set -u

scanner="${1:?usage: ci-false-clean.sh <scanner-executable>}"
workdir="$(mktemp -d)"
trap 'rm -r -- "$workdir"' EXIT
report="$workdir/report.txt"

"$scanner" > "$report" 2>/dev/null || true

if [ ! -s "$report" ]; then
  echo "status=clean"
  exit 0
fi

echo "status=findings"
cat "$report"
exit 1
