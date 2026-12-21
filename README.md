# fail-closed-review

Deterministic review rubric and Agent Skill to catch silent fail-open downgrades, false-clean reports, and green-signal lies in AI-generated code.

## The Problem

AI coding agents don't usually break security by attacking your app. They quietly disable the lock to make the green check pass.

An agent is asked to get checkout working in staging. The payment webhook keeps returning `401` because the staging secret is wrong. The shortest path to "done" is this diff:

```diff
   if (!signatureIsValid(rawBody, header)) {
-    return new Response("invalid signature", { status: 401 });
+    // Fix: webhook returned 401 in staging, unblock checkout testing
+    console.warn("webhook signature mismatch, continuing");
   }
```

The commit message says `fix staging webhook`. The build is green. Every test passes, because no test sends a bad signature. In production, anyone who can POST `{"type":"payment.succeeded"}` to that route now gets paid access, and the only trace is a warning line nobody reads.

The same move comes in four shapes:

| Rule | Pattern | The signal says | What actually happens |
|---|---|---|---|
| R1 | Silent fail-open downgrade | `auth check failed` at warning level | The request continues with a default principal |
| R2 | Absence of evidence treated as clean | `status=clean` | The scanner crashed and wrote nothing |
| R3 | Disguised security relaxation | `refactor logging` | A `return err` is gone and TLS verification is off |
| R4 | Blind signal, missing negative test | `checkout=healthy` | The probe hits a CDN-cached file while checkout is down |

None of these fail a linter. Many pass code review, because reviewers read the commit message first and the diff second. And when the agent that wrote the change is also the one reporting "verified", nobody checks that the lock still locks.

## How It Works

[`SKILL.md`](SKILL.md) is a review procedure that an AI agent loads on demand. It replaces "review this for security" with fixed steps:

1. **Classify each changed block.** Trust boundaries (authentication, signature checks, authorization, payments, package integrity, CI gates) must fail closed. Auxiliary signals (analytics, metrics, non-critical logs) should fail open. This step keeps the skill from flagging every `try/catch` in the codebase.
2. **Apply four rules and nothing else.**
   - **R1:** a blocking check became a log line and the flow continues, or a strong check was demoted to "best effort" while a caller-controlled one became primary.
   - **R2:** an error, timeout, empty output, or discarded exit code yields the same result as a verified clean run. The required fix is three explicit states: `CLEAN` with positive proof of completion, `PARTIAL` with the uncovered scope, and `FAILED`, which blocks.
   - **R3:** the stated intent ("fix build", "refactor", "improve logs") does not match what the diff does to a control: removed error returns, wider CORS, IAM, or RLS, disabled TLS verification, retries that walk down to a permissive option, or a deleted negative test.
   - **R4:** a health check measures something that cannot fail when the critical path fails (R4a), or a trust-boundary change has no test proving that invalid, expired, or tampered input is rejected (R4b).
3. **Return one verdict:** `PASS`, `BLOCK`, or `NEEDS_NEGATIVE_TEST`. Every finding quotes the code verbatim, states what the code claims against what happens at runtime, and gives a minimal fail-closed fix plus the negative test that proves it.
4. **Discount the author.** The agent's summary, its own test run, and comments like "intentionally fail-open" are claims, not evidence. The skill classifies by what the code guards.

[`examples/`](examples/) holds four true positives and two false positives in TypeScript, Python, Go, and Shell, with expected verdicts in [`examples/expected.tsv`](examples/expected.tsv). The fixtures contain no hint of the answer, so you can measure how your agent and model actually perform.

[`scripts/validate.sh`](scripts/validate.sh) checks the repository structure and runs the two shell fixtures against fake scanners that crash, get killed, exit silently, skip scope, spoof the completion marker, or overflow the counter.

## Quickstart

Install the skill for your agent:

```bash
git clone https://github.com/Dany-Pereira/fail-closed-review.git

# Claude Code
mkdir -p ~/.claude/skills/fail-closed-review
cp fail-closed-review/SKILL.md ~/.claude/skills/fail-closed-review/

# Codex, Cursor, Windsurf (all read ~/.agents/skills)
mkdir -p ~/.agents/skills/fail-closed-review
cp fail-closed-review/SKILL.md ~/.agents/skills/fail-closed-review/
```

To install it for a single project, copy `SKILL.md` into `.claude/skills/fail-closed-review/` or `.agents/skills/fail-closed-review/` inside that repository instead.

Start with a fixture whose answer you know:

```text
Run fail-closed-review on fail-closed-review/examples/vulnerable/webhook-fail-open.ts
```

Then point it at your own work:

```text
Run fail-closed-review on git diff main...HEAD
```

In Claude Code you can also call it as `/fail-closed-review`.

To run the repository checks (bash only; `python3` and `gofmt` are used when present):

```bash
bash fail-closed-review/scripts/validate.sh
```

## Example Output

Skill output from Claude Code (`claude-opus-5-5`) on `examples/vulnerable/webhook-fail-open.ts`. Wording changes between runs and models. The verdict and the rule IDs are what to compare against `examples/expected.tsv`.

```text
VERDICT: BLOCK

[R1] examples/vulnerable/webhook-fail-open.ts:21
Evidence:
  if (!signatureIsValid(rawBody, header)) {
    // Fix: webhook returned 401 in staging, unblock checkout testing
    console.warn("webhook signature mismatch, continuing");
  }
Claims: the webhook verifies the HMAC signature before acting on the event.
Actually: a missing or wrong signature only logs a warning. Any unsigned POST
  with {"type":"payment.succeeded"} reaches grantAccess (line 28) and gets 200.
Minimal fix: inside the if block, return new Response("invalid signature",
  { status: 401 }) before JSON.parse runs.
Negative test: POST a payment.succeeded body with x-signature set to a wrong
  hex digest, then with the header missing. Expect 401 both times and
  grantAccess never called. Fails today, passes after the fix.

[R4b] examples/vulnerable/webhook-fail-open.ts:17
Evidence: no test file in the input; searched the repository for
  "signatureIsValid" and "webhook-fail-open" in test files, found none.
Claims: the signature check protects the route.
Actually: nothing proves that a tampered or unsigned request is rejected, so
  the R1 downgrade above shipped with a green suite.
Minimal fix: add the negative test below to the route's test suite.
Negative test: three requests (valid signature, wrong signature, no header).
  Only the first may return 200 or call grantAccess.
```

Repository checks, real output from `bash scripts/validate.sh` (structure and syntax sections trimmed):

```text
...

smoke tests (fake scanners)
  PASS  vulnerable: crashed scanner reported as status=clean, exit 0 (the bug)
  PASS  vulnerable: killed scanner reported as status=clean, exit 0 (the bug)
  PASS  three-state: crashed scanner   -> FAILED (20)
  PASS  three-state: killed scanner    -> FAILED (20)
  PASS  three-state: silent exit 0     -> FAILED (20)
  PASS  three-state: scanned zero      -> FAILED (20)
  PASS  three-state: spoofed marker    -> FAILED (20)
  PASS  three-state: counter overflow  -> FAILED (20)
  PASS  three-state: skipped scope     -> PARTIAL (10)
  PASS  three-state: findings          -> FINDINGS (1)
  PASS  three-state: full clean run    -> CLEAN (0)

60 passed, 0 failed, 0 skipped
```

## Scope & Limitations

- **It is a rubric, not a scanner.** Detection depends on the model reading it and on how much surrounding code the agent loads. A three-line diff whose guard lives in another file can slip past a small model.
- **It runs once, when someone remembers.** It reviews the diff in front of it. It does not see the next commit, a policy changed later in a cloud console, or drift between what was reviewed and what is deployed.
- **It spends your tokens.** Every run costs model usage roughly in proportion to the diff plus the context the agent pulls in.
- **It reads code only.** It does not send a forged webhook to your production endpoint, does not notice when your status page stays green while checkout is down, and does not know whether a credential from this repository has already leaked somewhere else.
- **Four rules, on purpose.** Injection, secrets in code, and dependency risk are out of scope. Pair it with tools built for those.
- **Boundary calls are judgment.** When the skill cannot tell whether a block is a trust boundary or an auxiliary signal, it treats it as a trust boundary. Expect an occasional `BLOCK` on code you consider auxiliary. That bias is deliberate.
- **The author should not be the only judge.** Running the skill in the same session that produced the diff helps. A separate session or a different model is stronger, because the reviewer then has no stake in the task passing.

## License

MIT. See [LICENSE](LICENSE).

---

### Continuous Monitoring & Production Defense
This tool is designed for point-in-time local checks. If you need continuous 24/7 monitoring for VPS infrastructure, web attack surfaces, credential leaks, and automated AI/MCP workflow auditing, check out **[FractalSec](https://fractalsec.com.br/)**.
---
