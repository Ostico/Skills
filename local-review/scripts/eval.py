#!/usr/bin/env python3
"""Evaluation harness for local-review.

Usage:
  eval.py run [--cases FILE] [--only NAME[,NAME]] [--t1 auto|off] [--max-tasks N]
              [--opus-budget-usd USD] [--no-hints]
  eval.py score RESULT.json

`run` reviews each case (a repo, a base and a head, plus the findings a reference reviewer made)
and writes eval/results/<stamp>.json and .md: recall against the expected findings, Claude calls,
cost and tokens, local tokens, wall time. Each kept finding has a "user_verdict" field: set it to
"accept" or "reject" in the JSON, then `score` counts the rejected findings per case and checks
the targets (golden cases found, recall >= 60%, at most one rejected finding per case).

Cases file (TOML; default eval/cases.local.toml, which git ignores; format in
eval/cases.example.toml):

  [[case]]
  name = "pr-12"
  repo = "/path/to/repo"
  base = "<sha>"
  head = "<sha>"
  golden = true                 # optional: the run must find every expect
  hints = "text"                # optional: passed as --hints (skip with --no-hints)
  [[case.expect]]
  id = "short-id"
  file = "src/Some/File.ext"    # optional: an evidence item must cite this file
  match = ["regex", "regex"]    # all must match the finding's text (case-insensitive)
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

SKILL = Path(__file__).resolve().parent.parent
LR = SKILL / "scripts" / "local_review.py"
RESULTS = SKILL / "eval" / "results"


def finding_text(f: dict) -> str:
    return " ".join([f.get("title") or "", json.dumps(f.get("scenario") or {}),
                     f.get("suggested_fix") or "",
                     " ".join(e.get("quote", "") for e in f.get("evidence", []))])


def matches(exp: dict, f: dict) -> bool:
    text = finding_text(f)
    if not all(re.search(rx, text, re.I | re.S) for rx in exp.get("match", [])):
        return False
    if exp.get("file"):
        want = exp["file"].removeprefix("./")
        return any(e["file"].removeprefix("./") == want or e["file"].endswith("/" + want)
                   for e in f.get("evidence", []))
    return True


def run_case(case: dict, args, stamp: str) -> dict:
    run_dir = RESULTS / stamp / case["name"]
    cmd = [sys.executable, str(LR), "--repo", case["repo"], "--base", case["base"], "--head",
           case["head"], "--run", str(run_dir), "--t1", args.t1,
           # The PR's review comments may hold the reference reviewer's findings: never read them.
           "--no-pr-comments"]
    if args.max_tasks:
        cmd += ["--max-tasks", str(args.max_tasks)]
    if args.opus_budget_usd:
        cmd += ["--opus-budget-usd", str(args.opus_budget_usd)]
    hinted = bool(case.get("hints")) and not args.no_hints
    if hinted:
        hints = RESULTS / stamp / f"{case['name']}.hints.md"
        hints.write_text(case["hints"].strip() + "\n")
        cmd += ["--hints", str(hints)]
    print(f"== {case['name']}: {' '.join(cmd)}", file=sys.stderr, flush=True)
    p = subprocess.run(cmd)
    v = json.loads((run_dir / "verdicts.json").read_text()) if (run_dir / "verdicts.json").exists() else {}
    cost = json.loads((run_dir / "cost.json").read_text()) if (run_dir / "cost.json").exists() else {}
    kept = v.get("kept", [])
    others = [*v.get("rejected", []), *[d["finding"] for d in v.get("dropped", [])]]
    exp_res = []
    for exp in case.get("expect", []):
        # A finding the judge marked "intended" says the behaviour is wanted: that is a miss.
        hit = next((f["task"] for f in kept if (f.get("verdict") or {}).get("severity") != "intended" and matches(exp, f)), None)
        seen = next((f["task"] for f in others if matches(exp, f)), None)
        exp_res.append({"id": exp["id"], "found_by": hit, "seen_not_kept": seen if not hit else None})
    n = len(exp_res)
    return {
        "name": case["name"], "golden": case.get("golden", False), "exit": p.returncode, "hints": hinted,
        "run": str(run_dir), "expects": exp_res,
        "recall": (sum(1 for e in exp_res if e["found_by"]) / n) if n else None,
        "kept": [{"task": f["task"], "severity": f["verdict"]["severity"], "title": f["title"],
                  "user_verdict": ""} for f in kept],
        "opus_calls": cost.get("opus_calls", 0), "opus_usd": round(cost.get("opus_usd", 0), 3),
        "opus_tokens": [cost.get("opus_in", 0), cost.get("opus_out", 0)],
        "local_tokens": [cost.get("local_in", 0), cost.get("local_out", 0)],
        "wall_s": round(sum((cost.get("stages") or {}).values())),
    }


def render(results: list[dict]) -> str:
    out = ["| case | exit | recall | kept | Claude calls | Claude USD | local tokens in/out | wall s |",
           "|---|---|---|---|---|---|---|---|"]
    for r in results:
        rec = "n/a" if r["recall"] is None else f"{r['recall']:.0%}"
        out.append(f"| {r['name']}{' (golden)' if r['golden'] else ''}{' (hints)' if r.get('hints') else ''} | {r['exit']} | {rec} | {len(r['kept'])} | "
                   f"{r['opus_calls']} | {r['opus_usd']} | {r['local_tokens'][0]}/{r['local_tokens'][1]} | {r['wall_s']} |")
    out.append("")
    for r in results:
        out.append(f"## {r['name']}\n\nRun: `{r['run']}`\n")
        for e in r["expects"]:
            state = f"found by {e['found_by']}" if e["found_by"] else (
                f"seen in {e['seen_not_kept']} but not kept" if e["seen_not_kept"] else "missed")
            out.append(f"- expect `{e['id']}`: {state}")
        for f in r["kept"]:
            out.append(f"- kept `{f['task']}` [{f['severity']}] {f['title']}")
        out.append("")
    return "\n".join(out)


def score(path: Path) -> int:
    results = json.loads(path.read_text())
    ok = True
    recalls = []
    for r in results:
        rej = sum(1 for f in r["kept"] if f["user_verdict"] == "reject")
        unmarked = sum(1 for f in r["kept"] if f["user_verdict"] not in ("accept", "reject"))
        golden_ok = all(e["found_by"] for e in r["expects"]) if r["golden"] else None
        if r["recall"] is not None and not r["golden"]:
            recalls.append(r["recall"])
        print(f"{r['name']}: rejected {rej}, unmarked {unmarked}"
              + (f", golden {'found' if golden_ok else 'MISSED'}" if r["golden"] else "")
              + ("" if r["recall"] is None else f", recall {r['recall']:.0%}"))
        ok &= rej <= 1 and golden_ok is not False
    if recalls:
        mean = sum(recalls) / len(recalls)
        print(f"regression recall: {mean:.0%} over {len(recalls)} case(s) (target 60%)")
        ok &= mean >= 0.6
    print("targets met" if ok else "targets NOT met")
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("--cases", default=str(SKILL / "eval" / "cases.local.toml"))
    r.add_argument("--only")
    r.add_argument("--t1", choices=["auto", "off"], default="off")
    r.add_argument("--max-tasks", type=int)
    r.add_argument("--opus-budget-usd", type=float)
    r.add_argument("--no-hints", action="store_true", help="ignore the cases' hints")
    s = sub.add_parser("score")
    s.add_argument("result")
    args = ap.parse_args()
    if args.cmd == "score":
        return score(Path(args.result))
    with open(args.cases, "rb") as f:
        cases = tomllib.load(f)["case"]
    if args.only:
        names = set(args.only.split(","))
        cases = [c for c in cases if c["name"] in names]
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    (RESULTS / stamp).mkdir(parents=True, exist_ok=True)
    results = [run_case(c, args, stamp) for c in cases]
    jpath = RESULTS / f"{stamp}.json"
    jpath.write_text(json.dumps(results, indent=2, ensure_ascii=False) + "\n")
    (RESULTS / f"{stamp}.md").write_text(render(results))
    print(render(results))
    print(f"results: {jpath}\nmark each kept finding's user_verdict, then: eval.py score {jpath}")
    missed = [r["name"] for r in results if r["golden"] and not all(e["found_by"] for e in r["expects"])]
    if missed:
        print(f"golden case missed: {', '.join(missed)}", file=sys.stderr)
    return 1 if missed else 0


if __name__ == "__main__":
    sys.exit(main())
