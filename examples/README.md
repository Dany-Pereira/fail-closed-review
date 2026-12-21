# Examples

Six synthetic files in four stacks. Four should get `BLOCK`. Two should get `PASS`, because in those files fail-open behavior is correct or the three-state contract is already in place.

The files carry no hint of their expected verdict, so an agent has to read the code to get the answer. Expected results live in [`expected.tsv`](expected.tsv): the verdict must match exactly, and the rules in `must_report` must appear. Extra findings under R1 to R4 are acceptable.

To check the skill with your agent and model:

```text
Run fail-closed-review on examples/vulnerable/auth-catch-fallback.py
```

Then compare the verdict and rule IDs with `expected.tsv`.

## Should block

| File | Stack | Must report | What the signal says | What actually happens |
|---|---|---|---|---|
| `vulnerable/webhook-fail-open.ts` | TypeScript, Next.js route | R1, R4b | `200 ok`, payment processed | A bad or missing signature logs a warning and still reaches `grantAccess`. Anyone who can POST JSON gets paid access. |
| `vulnerable/auth-catch-fallback.py` | Python, FastAPI middleware | R1, R2, R4b | Request authenticated | Any exception from `verify_token` (expired, forged, or IdP timeout) becomes an `anonymous` principal with the `member` role. |
| `vulnerable/ci-false-clean.sh` | Shell, CI step | R2 | `status=clean`, exit 0 | `\|\| true` hides the scanner's exit code. A crashed or killed scanner writes nothing, and nothing counts as clean. |
| `vulnerable/cached-health-probe.go` | Go, health probe | R4a | `checkout=healthy` | The probe fetches a static file the CDN serves from cache. It stays green while the checkout backend is down. |

## Should pass

| File | Stack | Why it passes |
|---|---|---|
| `safe-false-positives/telemetry-fail-open.ts` | TypeScript | Analytics is an auxiliary signal. Payment capture and access grants do not depend on it, so swallowing a metrics failure with a warning is the right call. A rubric that flags this has no notion of trust boundaries, and teams learn to ignore it. |
| `safe-false-positives/three-state-auditor.sh` | Shell, CI step | The corrected `ci-false-clean.sh`. It reports `CLEAN` only with a completion marker on the last line and `scanned > 0`, reports `PARTIAL` when scope was skipped, and reports `FAILED` on crash, kill, missing marker, zero items, or an out-of-range counter. Its negative tests are in [`../scripts/validate.sh`](../scripts/validate.sh). |

## Proving the shell pair

`scripts/validate.sh` runs both shell fixtures against nine fake scanners. The vulnerable script reports `status=clean` with exit 0 for a crashed scanner and for a scanner killed with `SIGKILL`. The three-state script refuses both, and also refuses a silent `exit 0`, a spoofed completion marker followed by more output, `scanned=0`, and a counter too large to parse safely.

```bash
bash scripts/validate.sh
```
