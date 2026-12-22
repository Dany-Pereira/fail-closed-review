#!/usr/bin/env bash
# Negative tests for the three-state audit wrapper.
# Usage: three-state-auditor.test.sh <path-to-three-state-auditor.sh>
# Every scanner failure mode must end in a non-success exit code.
set -u

auditor="${1:?usage: three-state-auditor.test.sh <path-to-three-state-auditor.sh>}"
tmp="$(mktemp -d)"
trap 'rm -r -- "$tmp"' EXIT
passed=0
failed=0

fake() {
  # fake <name> <body>: writes an executable scanner stub.
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$tmp/$1"
  chmod +x "$tmp/$1"
}

fake crashed   'echo "scanner: rules file not found" >&2; exit 2'
fake killed    'kill -9 $$'
fake silent    'exit 0'
fake zero      'echo "SCAN_COMPLETE scanned=0 skipped=0"; exit 0'
fake spoofed   'echo "SCAN_COMPLETE scanned=12 skipped=0"; echo "src/app.ts: parse error"; exit 0'
fake overflow  'echo "SCAN_COMPLETE scanned=99999999999 skipped=0"; exit 0'
fake negative  'echo "SCAN_COMPLETE scanned=-1 skipped=0"; exit 0'
fake crlf      'printf "SCAN_COMPLETE scanned=3 skipped=0\r\n"; exit 0'
fake partial   'echo "SCAN_COMPLETE scanned=40 skipped=2"; exit 0'
fake findings  'echo "src/api/webhook.ts:21 signature check bypassed"; echo "SCAN_COMPLETE scanned=42 skipped=0"; exit 1'
fake clean     'echo "SCAN_COMPLETE scanned=42 skipped=0"; exit 0'

expect() {
  # expect <scanner> <exit-code> <first-line-prefix> <description>
  local out code first
  out="$(bash "$auditor" "$tmp/$1" 2>/dev/null)"
  code=$?
  first="$(printf '%s\n' "$out" | head -n 1)"
  if [ "$code" -eq "$2" ] && [ "${first#"$3"}" != "$first" ]; then
    passed=$((passed + 1)); printf '  PASS  %s\n' "$4"
  else
    failed=$((failed + 1)); printf '  FAIL  %s (got exit %s: %s)\n' "$4" "$code" "$first"
  fi
}

expect crashed  20 "state=FAILED reason=scanner_exit_2"        "crashed scanner   -> FAILED (20)"
expect killed   20 "state=FAILED reason=scanner_exit_137"      "killed scanner    -> FAILED (20)"
expect silent   20 "state=FAILED reason=no_completion_marker"  "silent exit 0     -> FAILED (20)"
expect zero     20 "state=FAILED reason=scanned_zero_items"    "scanned zero      -> FAILED (20)"
expect spoofed  20 "state=FAILED reason=no_completion_marker"  "spoofed marker    -> FAILED (20)"
expect overflow 20 "state=FAILED reason=no_completion_marker"  "counter overflow  -> FAILED (20)"
expect negative 20 "state=FAILED reason=no_completion_marker"  "negative counter  -> FAILED (20)"
expect crlf     20 "state=FAILED reason=no_completion_marker"  "CRLF marker       -> FAILED (20)"
expect partial  10 "state=PARTIAL"                             "skipped scope     -> PARTIAL (10)"
expect findings 1  "state=FINDINGS"                            "findings          -> FINDINGS (1)"
expect clean    0  "state=CLEAN scanned=42"                    "full clean run    -> CLEAN (0)"

printf '  %d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
