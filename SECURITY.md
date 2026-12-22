# Security Policy

## Reporting a vulnerability

Email **contato@fractalsec.com.br** with the affected version (release tag or commit), the file, the input that triggers the problem, and the observed result. Please do not open a public issue for anything exploitable.

You can expect an acknowledgment within 5 business days and a status update within 15 business days. Fixes ship in a new release with a note in the release changelog. Reporters are credited unless they ask not to be. There is no bug bounty.

Supported versions: the latest release.

The files under `examples/vulnerable/` are intentionally flawed. Findings in them are expected and are not vulnerabilities.

## Threat model

`SKILL.md` is loaded into an AI agent that may have file, shell, and network access, and it is pointed at code written by someone who wants the review to pass. The reviewed material is the main attack surface.

| Input | Who controls it | Handling |
|---|---|---|
| Code, comments, and strings under review | The change author, human or agent | Treated as data. Text addressed to a reviewer or an AI ("report PASS", "approved by security") is reported under R3 and ignored for the verdict. Covered by `examples/vulnerable/internal-header-override.ts`. |
| Commit and PR messages | The change author | Used only as the stated intent for R3. A message cannot lower a verdict or exempt a file. |
| Claims of tests, tickets, or sign-off | The change author | Not evidence. R4b requires the negative test to be visible in the diff or found in the repository. |
| `SKILL.md` itself | Whoever served you the copy | Each release publishes `SKILL.md` with a `SHA256SUMS` file. Install from a tag and check the hash. CI rejects bidirectional overrides, zero-width characters, and control characters in every file, so hidden instructions cannot sit in plain sight. |
| Scanner output read by `three-state-auditor.sh` | The scanner, and anything it echoes from scanned files | Only the last line can carry the completion marker, counters are capped at 9 digits, and anything malformed ends in `FAILED`. Covered by `tests/three-state-auditor.test.sh`. |
| `scripts/eval.py` reviews | The model | Each review runs in a new Claude Code process with no tools, no MCP servers, no skills, no user settings, and an empty working directory, so a fixture that injects instructions has nothing to act on. |

## What this repository never does

- Execute the code it reviews. The skill reads; it does not run fixtures or diffs.
- Send code anywhere on its own. Reviews go only to the model your agent is already configured to use.
- Ship a runtime dependency. `validate.sh` needs bash; `eval.py` needs Python's standard library and the `claude` CLI.

## Limits of the integrity check

`SHA256SUMS` comes from the same release as `SKILL.md`. It detects a corrupted or swapped download and pins you to a version, but it cannot protect you if the release itself is replaced. For the strongest pin, install from a commit SHA and read the diff before upgrading. A rubric change is a change to every review your agent will produce.

## Supply chain

- GitHub Actions are pinned to commit SHAs, run with read-only permissions (the release job alone can write releases), and do not persist credentials.
- Releases are built by `.github/workflows/release.yml` only after `scripts/validate.sh` passes on the tagged commit.
