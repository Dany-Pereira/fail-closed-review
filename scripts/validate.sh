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

text_files() {
  # Every tracked or untracked file that .gitignore does not exclude.
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git ls-files --cached --others --exclude-standard
  else
    find . -path ./.git -prune -o -type f -print | sed 's|^\./||'
  fi
}

# ---------------------------------------------------------------- structure
section "structure"

for f in README.md SKILL.md SECURITY.md CONTRIBUTING.md LICENSE .gitignore \
         .github/workflows/validate.yml .github/workflows/release.yml \
         examples/README.md examples/expected.tsv \
         tests/three-state-auditor.test.sh scripts/eval.py; do
  check "required file: $f" test -s "$f"
done

check "LICENSE is MIT" grep -q '^MIT License$' LICENSE
check "SECURITY.md has reporting address" grep -Fq 'contato@fractalsec.com.br' SECURITY.md
check "SECURITY.md has a threat model" grep -q '^## Threat model$' SECURITY.md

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

actions_pinned() {
  ! grep -hE '^[[:space:]]*-?[[:space:]]*uses:' .github/workflows/*.yml | grep -vqE 'uses: [^@]+@[0-9a-f]{40}( |$)'
}
check "GitHub Actions pinned to commit SHAs" actions_pinned

# ---------------------------------------------------------------- SKILL.md
section "SKILL.md"

check "frontmatter opens on line 1" test "$(head -n 1 SKILL.md)" = "---"
check "frontmatter name" grep -Eq '^name: fail-closed-review$' SKILL.md
check "frontmatter description" grep -Eq '^description: .{40,}' SKILL.md
check "defines untrusted input handling" grep -q '^## Untrusted input$' SKILL.md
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
  [ "$got" = "## The Problem|## How It Works|## Quickstart|## Example Output|## Measured Results|## Scope & Limitations|## Security Model|## Roadmap|## Beyond a single review|## License|" ]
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

printable_ascii_only() {
  # Every file must be printable ASCII plus tab and newline. This rules out
  # bidirectional overrides, zero-width characters, BOMs, and control bytes.
  # SKILL.md is loaded into an agent's context, so hidden text there is an
  # injection vector.
  local f bad=0 pattern
  pattern="$(printf '[\001-\010\013-\037\177-\377]')"
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    if LC_ALL=C grep -q "$pattern" -- "$f"; then
      printf '        non-printable or non-ASCII byte in %s\n' "$f"
      bad=1
    fi
  done < <(text_files)
  [ "$bad" -eq 0 ]
}
check "every file is printable ASCII (no bidi, zero-width, or control chars)" printable_ascii_only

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

manifest_rows_valid() {
  local file verdict rules context extra
  while IFS=$'\t' read -r file verdict rules context extra; do
    case "$file" in '#'*|'') continue ;; esac
    [ -z "$extra" ] && [ -n "$context" ] || return 1
    case "$file:$verdict" in
      vulnerable/*:BLOCK|vulnerable/*:NEEDS_NEGATIVE_TEST) [ "$rules" != "none" ] || return 1 ;;
      safe-false-positives/*:PASS) [ "$rules" = "none" ] || return 1 ;;
      *) return 1 ;;
    esac
    [[ "$rules" =~ ^(none|R[1-3](,R[1-3]|,R4[ab])*|R4[ab](,R4[ab])*)$ ]] || return 1
    if [ "$context" != "-" ]; then
      [ -f "$context" ] || return 1
    fi
  done < examples/expected.tsv
}
check "expected.tsv rows are well formed" manifest_rows_valid

no_answer_leaks() {
  ! grep -rEqi 'expect(ed)?=|fixture:|true positive|false positive|vulnerab' \
    examples/vulnerable examples/safe-false-positives
}
check "fixtures do not reveal their expected verdict" no_answer_leaks

for f in examples/vulnerable/*.sh examples/safe-false-positives/*.sh tests/*.sh scripts/*.sh; do
  check "bash syntax: $f" bash -n "$f"
done

if command -v python3 >/dev/null 2>&1; then
  for f in examples/vulnerable/*.py scripts/*.py; do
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
section "smoke tests: the false-clean bug is real"

printf '#!/usr/bin/env bash\necho "scanner: rules file not found" >&2; exit 2\n' > "$tmp/crashed"
printf '#!/usr/bin/env bash\nkill -9 $$\n' > "$tmp/killed"
chmod +x "$tmp/crashed" "$tmp/killed"

reports_clean() {
  local out code
  out="$(bash examples/vulnerable/ci-false-clean.sh "$tmp/$1" 2>/dev/null)"
  code=$?
  [ "$code" -eq 0 ] && [ "$out" = "status=clean" ]
}
check "ci-false-clean.sh: crashed scanner reported as status=clean, exit 0" reports_clean crashed
check "ci-false-clean.sh: killed scanner reported as status=clean, exit 0" reports_clean killed

section "negative tests: three-state-auditor.sh"

bash tests/three-state-auditor.test.sh examples/safe-false-positives/three-state-auditor.sh > "$tmp/three.txt"
three_code=$?
grep -E '^  (PASS|FAIL)  ' "$tmp/three.txt"
passed=$((passed + $(grep -c '^  PASS  ' "$tmp/three.txt")))
failed=$((failed + $(grep -c '^  FAIL  ' "$tmp/three.txt")))
if [ "$three_code" -ne 0 ] && ! grep -q '^  FAIL  ' "$tmp/three.txt"; then
  ko "three-state test suite exited $three_code without reporting a failure"
fi

# ---------------------------------------------------------------- summary
printf '\n%d passed, %d failed, %d skipped\n' "$passed" "$failed" "$skipped"
[ "$failed" -eq 0 ]
