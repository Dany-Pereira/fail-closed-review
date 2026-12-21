#!/usr/bin/env bash
# Structure checks and fixture smoke tests for fail-closed-review.
# Requires bash only. Uses python3 and gofmt for syntax checks when present.
# Exit 0 only if every check passes.
set -u

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 2

passed=0
failed=0
skipped=0

ok()   { passed=$((passed + 1)); printf '  PASS  %s\n' "$1"; }
ko()   { failed=$((failed + 1)); printf '  FAIL  %s\n' "$1"; }
skip() { skipped=$((skipped + 1)); printf '  SKIP  %s\n' "$1"; }
check() { local desc="$1"; shift; if "$@"; then ok "$desc"; else ko "$desc"; fi; }
section() { printf '\n%s\n' "$1"; }

tmp="$(mktemp -d)"
trap 'rm -r -- "$tmp"' EXIT

# ---------------------------------------------------------------- structure
section "structure"

for f in README.md SKILL.md SECURITY.md LICENSE .gitignore \
         .github/workflows/validate.yml examples/README.md examples/expected.tsv; do
  check "required file: $f" test -s "$f"
done

check "LICENSE is MIT" grep -q '^MIT License$' LICENSE
check "SECURITY.md has reporting address" grep -Fq 'contato@fractalsec.com.br' SECURITY.md

for entry in '.env*' '.claude/' '.gemini/' '.agents/' 'CLAUDE.md' 'GEMINI.md' \
             'HANDOFF.md' 'Plaintext.txt' 'teste_*' '.mcp.local.json' '.DS_Store' \
             'venv/' '__pycache__/' 'node_modules/'; do
  check ".gitignore blocks $entry" grep -Fxq -- "$entry" .gitignore
done

forbidden_files() {
  [ -z "$(find . -path ./.git -prune -o \( -name CLAUDE.md -o -name GEMINI.md \
    -o -name HANDOFF.md -o -name Plaintext.txt -o -name '.claude' -o -name '.gemini' \
    -o -name '.env' -o -name '.env.*' \) -print)" ]
}
check "no agent config or env files in the tree" forbidden_files

# ---------------------------------------------------------------- SKILL.md
section "SKILL.md"

check "frontmatter opens on line 1" test "$(head -n 1 SKILL.md)" = "---"
check "frontmatter name" grep -Eq '^name: fail-closed-review$' SKILL.md
check "frontmatter description" grep -Eq '^description: .{40,}' SKILL.md
for r in R1 R2 R3 R4; do
  check "defines rule $r" grep -Eq "^### $r: " SKILL.md
done
for v in PASS BLOCK NEEDS_NEGATIVE_TEST; do
  check "defines verdict $v" grep -Eq "^- \`$v\`: " SKILL.md
done
for s in CLEAN PARTIAL FAILED; do
  check "defines three-state $s" grep -Eq "^- \`$s\`: " SKILL.md
done

# ---------------------------------------------------------------- README.md
section "README.md"

sections_in_order() {
  local got
  got="$(grep -E '^## ' README.md | tr '\n' '|')"
  [ "$got" = "## The Problem|## How It Works|## Quickstart|## Example Output|## Scope & Limitations|## License|" ]
}
check "sections present and in order" sections_in_order

cat > "$tmp/footer.md" <<'FOOTER'
---

### Continuous Monitoring & Production Defense
This tool is designed for point-in-time local checks. If you need continuous 24/7 monitoring for VPS infrastructure, web attack surfaces, credential leaks, and automated AI/MCP workflow auditing, check out **[FractalSec](https://fractalsec.com.br/)**.
---
FOOTER
footer_matches() {
  tail -n "$(wc -l < "$tmp/footer.md")" README.md | cmp -s - "$tmp/footer.md"
}
check "ends with the standard footer" footer_matches

# ---------------------------------------------------------------- hygiene
section "hygiene"

no_dashes() {
  local em en
  em="$(printf '\342\200\224')"
  en="$(printf '\342\200\223')"
  ! grep -rqF --include='*.md' --exclude-dir=.git -e "$em" -e "$en" .
}
check "no em or en dashes in Markdown" no_dashes

only_documentation_ips() {
  local hits
  hits="$(grep -rEoh --exclude-dir=.git '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' . \
    | grep -Ev '^(192\.0\.2|198\.51\.100|203\.0\.113)\.' || true)"
  [ -z "$hits" ]
}
check "IPv4 literals limited to RFC 5737 ranges" only_documentation_ips

# ---------------------------------------------------------------- fixtures
section "fixtures"

manifest_consistent() {
  local listed actual
  listed="$(grep -v '^#' examples/expected.tsv | cut -f1 | sort)"
  actual="$(cd examples && find vulnerable safe-false-positives -type f | sort)"
  [ "$listed" = "$actual" ]
}
check "expected.tsv lists every fixture and nothing else" manifest_consistent

manifest_verdicts() {
  local file verdict rules
  while IFS=$'\t' read -r file verdict rules; do
    case "$file" in '#'*|'') continue ;; esac
    case "$file:$verdict" in
      vulnerable/*:BLOCK|vulnerable/*:NEEDS_NEGATIVE_TEST) ;;
      safe-false-positives/*:PASS) [ "$rules" = "none" ] || return 1 ;;
      *) return 1 ;;
    esac
    [[ "$rules" =~ ^(none|R[1-4][ab]?(,R[1-4][ab]?)*)$ ]] || return 1
  done < examples/expected.tsv
}
check "expected.tsv verdicts match folders" manifest_verdicts

no_answer_leaks() {
  ! grep -rEqi 'expect(ed)?=|fixture:|true positive|false positive|vulnerab' \
    examples/vulnerable examples/safe-false-positives
}
check "fixtures do not reveal their expected verdict" no_answer_leaks

for f in examples/vulnerable/*.sh examples/safe-false-positives/*.sh; do
  check "bash syntax: $f" bash -n "$f"
done

if command -v python3 >/dev/null 2>&1; then
  for f in examples/vulnerable/*.py; do
    check "python syntax: $f" python3 -I -c \
      'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' "$f"
  done
else
  skip "python syntax (python3 not found)"
fi

if command -v gofmt >/dev/null 2>&1; then
  for f in examples/vulnerable/*.go; do
    check "gofmt clean: $f" test -z "$(gofmt -l "$f")"
  done
else
  skip "gofmt (go not found)"
fi

# ---------------------------------------------------------------- smoke tests
section "smoke tests (fake scanners)"

fake() {
  # fake <name> <body>: writes an executable scanner stub into $tmp.
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$tmp/$1"
  chmod +x "$tmp/$1"
}

fake crashed   'echo "scanner: rules file not found" >&2; exit 2'
fake killed    'kill -9 $$'
fake silent    'exit 0'
fake zero      'echo "SCAN_COMPLETE scanned=0 skipped=0"; exit 0'
fake spoofed   'echo "SCAN_COMPLETE scanned=12 skipped=0"; echo "src/app.ts: parse error"; exit 0'
fake overflow  'echo "SCAN_COMPLETE scanned=99999999999 skipped=0"; exit 0'
fake partial   'echo "SCAN_COMPLETE scanned=40 skipped=2"; exit 0'
fake findings  'echo "src/api/webhook.ts:21 signature check bypassed"; echo "SCAN_COMPLETE scanned=42 skipped=0"; exit 1'
fake clean     'echo "SCAN_COMPLETE scanned=42 skipped=0"; exit 0'

run_case() {
  # run_case <script> <scanner> <expected-exit> <expected-first-line-prefix>
  local out code first
  out="$("$1" "$tmp/$2" 2>/dev/null)"
  code=$?
  first="$(printf '%s\n' "$out" | head -n 1)"
  [ "$code" -eq "$3" ] && [ "${first#"$4"}" != "$first" ]
}

vuln=examples/vulnerable/ci-false-clean.sh
safe=examples/safe-false-positives/three-state-auditor.sh

check "vulnerable: crashed scanner reported as status=clean, exit 0 (the bug)" \
  run_case "$vuln" crashed 0 "status=clean"
check "vulnerable: killed scanner reported as status=clean, exit 0 (the bug)" \
  run_case "$vuln" killed 0 "status=clean"

check "three-state: crashed scanner   -> FAILED (20)"  run_case "$safe" crashed  20 "state=FAILED reason=scanner_exit_2"
check "three-state: killed scanner    -> FAILED (20)"  run_case "$safe" killed   20 "state=FAILED reason=scanner_exit_137"
check "three-state: silent exit 0     -> FAILED (20)"  run_case "$safe" silent   20 "state=FAILED reason=no_completion_marker"
check "three-state: scanned zero      -> FAILED (20)"  run_case "$safe" zero     20 "state=FAILED reason=scanned_zero_items"
check "three-state: spoofed marker    -> FAILED (20)"  run_case "$safe" spoofed  20 "state=FAILED reason=no_completion_marker"
check "three-state: counter overflow  -> FAILED (20)"  run_case "$safe" overflow 20 "state=FAILED reason=no_completion_marker"
check "three-state: skipped scope     -> PARTIAL (10)" run_case "$safe" partial  10 "state=PARTIAL"
check "three-state: findings          -> FINDINGS (1)" run_case "$safe" findings 1  "state=FINDINGS"
check "three-state: full clean run    -> CLEAN (0)"    run_case "$safe" clean    0  "state=CLEAN scanned=42"

# ---------------------------------------------------------------- summary
printf '\n%d passed, %d failed, %d skipped\n' "$passed" "$failed" "$skipped"
[ "$failed" -eq 0 ]
