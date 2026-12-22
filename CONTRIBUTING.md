# Contributing

`fail-closed-review` stays narrow on purpose: four rules, three verdicts, no style advice. Changes that sharpen those are the easiest to merge. Changes that add a fifth concern belong in a different tool.

## Ground rules

- **Every rule change ships with a pair of fixtures.** One file the change must block, and one plausible file it must not block. A rule without a false-positive fixture is not reviewable.
- **Fixtures are blind.** No expected verdict, rule ID, or hint in the file or its comments. Results go in `examples/expected.tsv`. CI fails if a fixture says `expected=`, `fixture:`, `true positive`, `false positive`, or `vulnerable`.
- **Fixtures are synthetic.** Documentation ranges (RFC 5737, `2001:db8::/32`), `example.com`, and invented names only. No real hosts, IPs, keys, or customer data.
- **ASCII and visible.** No bidirectional overrides, zero-width characters, or control characters anywhere. CI enforces it, because `SKILL.md` is read by agents.
- **Plain prose.** No em dashes in Markdown (CI enforces it), no exclamation marks, and no claims the rubric cannot back.

## Adding or changing a fixture

1. Add the file under `examples/vulnerable/` or `examples/safe-false-positives/`.
2. Add a row to `examples/expected.tsv`: path, the one acceptable verdict, the rules the review must report, and any repository file the reviewer needs to see (`-` if none).
3. Describe it in `examples/README.md`.
4. Run the checks and, if you have the `claude` CLI, the eval:

```bash
bash scripts/validate.sh
python3 scripts/eval.py --runs 3 --out /tmp/fcr-eval
```

The eval spends model usage. Three runs over the current fixtures cost well under one US dollar on a mid-tier model; the script prints the reported cost.

## Changing SKILL.md

A change to `SKILL.md` changes every review that uses it. In the pull request, include the eval results before and after, per fixture, and say which model you measured. A wording change that loses a match on any fixture needs a reason.

## Layout

| Path | Purpose |
|---|---|
| `SKILL.md` | The rubric agents load. |
| `examples/` | Blind fixtures and `expected.tsv`. |
| `tests/` | Negative tests for executable fixtures. |
| `scripts/validate.sh` | Structure, hygiene, and smoke tests. Runs in CI. |
| `scripts/eval.py` | Isolated model runs scored against `expected.tsv`. Not run in CI, because it needs credentials and costs money. |
| `eval/` | Published eval results with model, date, and raw responses. |

## Pull requests

One topic per pull request. Describe what the change proves and what it does not.
