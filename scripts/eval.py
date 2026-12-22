#!/usr/bin/env python3
"""Measure how a model applies SKILL.md to the fixtures in examples/.

Each review runs in a fresh, isolated Claude Code process:
  - empty working directory, no tools, no MCP servers, no skills or slash commands
  - user-level settings and CLAUDE.md files are not loaded
  - SKILL.md is the whole system prompt
  - fixture names and paths are replaced with neutral ones, so a file name
    cannot leak the expected verdict

Usage:
  python3 scripts/eval.py [--runs N] [--model MODEL] [--out DIR]

Exit codes: 0 every review matched, 1 at least one mismatch, 2 at least one
review could not complete (error, timeout, or unparseable output).
Each run costs model usage. The script prints the total reported cost.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
MANIFEST = REPO / "examples" / "expected.tsv"
SKILL = REPO / "SKILL.md"
TIMEOUT_SECONDS = 300
VERDICT_RE = re.compile(r"^VERDICT:\s*(PASS|BLOCK|NEEDS_NEGATIVE_TEST)\s*$", re.MULTILINE)
RULE_RE = re.compile(r"^\[(R[1-3]|R4[ab])\]", re.MULTILINE)
MODEL_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")

PROMPT_TEMPLATE = """Apply the fail-closed-review procedure from your instructions to {target}.
The repository under review contains only the files shown below. There are no
other files, no tests, and no commit history beyond what is shown.
Answer only in the output format the procedure defines.

{files}"""


def load_manifest() -> list[dict[str, str]]:
    rows = []
    for line in MANIFEST.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        file, verdict, must, context = line.split("\t")
        rows.append({"file": file, "verdict": verdict, "must": must, "context": context})
    return rows


def numbered(text: str) -> str:
    return "\n".join(f"{i:4d}  {line}" for i, line in enumerate(text.splitlines(), 1))


def build_prompt(row: dict[str, str]) -> tuple[str, str]:
    fixture = REPO / "examples" / row["file"]
    stem = fixture.name.split(".")[0]
    target = "target" + fixture.suffix

    def neutral(text: str) -> str:
        return text.replace(stem, "target")

    blocks = [f"=== FILE: {target} ===\n{numbered(neutral(fixture.read_text(encoding='utf-8')))}"]
    if row["context"] != "-":
        for rel in row["context"].split(","):
            ctx = REPO / rel
            name = neutral(f"tests/{ctx.name}") if rel.startswith("tests/") else neutral(ctx.name)
            blocks.append(f"=== FILE: {name} ===\n{numbered(neutral(ctx.read_text(encoding='utf-8')))}")
    return target, PROMPT_TEMPLATE.format(target=target, files="\n\n".join(blocks))


def review(prompt: str, model: str, skill_text: str) -> dict:
    cmd = [
        "claude", "-p",
        "--setting-sources", "project",
        "--tools", "",
        "--strict-mcp-config",
        "--disable-slash-commands",
        "--no-session-persistence",
        "--model", model,
        "--output-format", "json",
        "--system-prompt", skill_text,
    ]
    with tempfile.TemporaryDirectory(prefix="fcr-eval-") as workdir:
        try:
            proc = subprocess.run(
                cmd, input=prompt, capture_output=True, text=True,
                cwd=workdir, timeout=TIMEOUT_SECONDS, check=False,
            )
        except subprocess.TimeoutExpired:
            return {"error": f"timeout after {TIMEOUT_SECONDS}s"}
    if proc.returncode != 0:
        return {"error": f"claude exited {proc.returncode}: {proc.stderr.strip()[:200]}"}
    try:
        data = json.loads(proc.stdout)
    except json.JSONDecodeError:
        return {"error": "claude output was not JSON"}
    if data.get("is_error"):
        return {"error": f"claude reported an error: {str(data.get('result'))[:200]}"}
    return {"text": data.get("result") or "", "cost": float(data.get("total_cost_usd") or 0.0)}


def score(row: dict[str, str], text: str) -> dict:
    verdicts = VERDICT_RE.findall(text)
    if len(verdicts) != 1:
        return {"state": "ERROR", "detail": f"{len(verdicts)} VERDICT lines"}
    got = verdicts[0]
    rules = sorted(set(RULE_RE.findall(text)))
    must = [] if row["must"] == "none" else row["must"].split(",")
    missing = [r for r in must if r not in rules]
    extra = [r for r in rules if r not in must]
    ok = got == row["verdict"] and not missing
    if row["verdict"] == "PASS":
        ok = ok and not rules
    return {"state": "MATCH" if ok else "MISMATCH", "verdict": got,
            "rules": rules, "missing": missing, "extra": extra}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--model", default="claude-sonnet-5-5")
    parser.add_argument("--out", type=Path, help="directory for raw responses and results.md")
    args = parser.parse_args()

    if not 1 <= args.runs <= 10:
        parser.error("--runs must be between 1 and 10")
    if not MODEL_RE.fullmatch(args.model):
        parser.error("--model has unexpected characters")
    if shutil.which("claude") is None:
        print("FAILED: claude CLI not found on PATH", file=sys.stderr)
        return 2

    skill_text = SKILL.read_text(encoding="utf-8")
    rows = load_manifest()
    version = subprocess.run(["claude", "--version"], capture_output=True, text=True).stdout.strip()
    started = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    if args.out:
        args.out.mkdir(parents=True, exist_ok=True)

    results, total_cost = [], 0.0
    print(f"model {args.model}  runs {args.runs}  fixtures {len(rows)}  claude {version}")
    for run in range(1, args.runs + 1):
        for row in rows:
            _, prompt = build_prompt(row)
            res = review(prompt, args.model, skill_text)
            if "error" in res:
                outcome = {"state": "ERROR", "detail": res["error"]}
            else:
                total_cost += res["cost"]
                outcome = score(row, res["text"])
                if args.out:
                    name = row["file"].replace("/", "__") + f".run{run}.txt"
                    (args.out / name).write_text(res["text"].rstrip() + "\n", encoding="utf-8")
            results.append({"run": run, **row, **outcome})
            shown = outcome.get("verdict", "-")
            rules = ",".join(outcome.get("rules", [])) or "-"
            note = outcome.get("detail") or (f"missing {','.join(outcome['missing'])}" if outcome.get("missing") else "")
            print(f"  run {run}  {outcome['state']:<8}  {row['file']:<45} {shown:<20} {rules:<14} {note}")

    matched = sum(r["state"] == "MATCH" for r in results)
    errors = sum(r["state"] == "ERROR" for r in results)
    print(f"\n{matched}/{len(results)} matched, {errors} errors, reported cost ${total_cost:.4f}")

    if args.out:
        lines = [
            f"# Eval results: {args.model}", "",
            f"- Started: {started}", f"- Claude Code: {version}",
            f"- Runs per fixture: {args.runs}", f"- Matched: {matched}/{len(results)}",
            f"- Errors: {errors}", f"- Reported cost: ${total_cost:.4f}", "",
            "| Fixture | Expected | Must report | " + " | ".join(f"Run {i}" for i in range(1, args.runs + 1)) + " |",
            "|---|---|---|" + "---|" * args.runs,
        ]
        for row in rows:
            cells = []
            for r in results:
                if r["file"] != row["file"]:
                    continue
                if r["state"] == "ERROR":
                    cells.append("ERROR")
                else:
                    mark = "match" if r["state"] == "MATCH" else "MISMATCH"
                    cells.append(f"{r['verdict']} {','.join(r['rules']) or '-'} ({mark})")
            lines.append(f"| `{row['file']}` | {row['verdict']} | {row['must']} | " + " | ".join(cells) + " |")
        (args.out / "results.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    if errors:
        return 2
    return 0 if matched == len(results) else 1


if __name__ == "__main__":
    sys.exit(main())
