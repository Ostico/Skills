#!/usr/bin/env python3
"""Print an eval case stub from the CodeRabbit comments of a pull request.

Usage: fetch_coderabbit.py OWNER/REPO PR_NUMBER --repo /path/to/local/clone [--bot coderabbit]

Reads (gh, read-only) the PR, its review comments and its reviews. The head of the case is the
commit of CodeRabbit's first review (the commit it reviewed); the base is the PR's base commit.
Each inline comment becomes an `expect` with `match = ["TODO"]`: replace TODO with one or two
regexes that a correct finding's text would contain, and delete the comments that are not bugs.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys


def gh(path: str):
    p = subprocess.run(["gh", "api", "--paginate", path], capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f"gh api {path}: {p.stderr.strip()}")
    # --paginate concatenates JSON arrays; join them.
    text = p.stdout.strip().replace("][", ",")
    return json.loads(text)


def first_line(body: str) -> str:
    for line in body.splitlines():
        line = re.sub(r"<[^>]+>|[_*`]", "", line).strip()
        if line and not re.match(r"(⚠️|🛠️|💡|📝|Potential issue|Refactor suggestion|Nitpick)", line):
            return line[:160]
    return ""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("slug")
    ap.add_argument("pr", type=int)
    ap.add_argument("--repo", required=True, help="local clone path for the case")
    ap.add_argument("--bot", default="coderabbit")
    a = ap.parse_args()
    pr = gh(f"repos/{a.slug}/pulls/{a.pr}")
    reviews = [r for r in gh(f"repos/{a.slug}/pulls/{a.pr}/reviews") if a.bot in r["user"]["login"].lower()]
    comments = [c for c in gh(f"repos/{a.slug}/pulls/{a.pr}/comments")
                if a.bot in c["user"]["login"].lower() and not c.get("in_reply_to_id")]
    head = reviews[0]["commit_id"] if reviews else pr["head"]["sha"]
    print(f'[[case]]\nname = "pr-{a.pr}"\nrepo = "{a.repo}"\nbase = "{pr["base"]["sha"]}"\nhead = "{head}"\n')
    for c in comments:
        if c.get("original_commit_id") and c["original_commit_id"] != head:
            continue  # a later review round, on another commit
        title = first_line(c["body"]).replace('"', "'")
        print(f'# {c["path"]}:{c.get("original_line") or c.get("line")}  {title}')
        print(f'[[case.expect]]\nid = "c{c["id"]}"\nfile = "{c["path"]}"\nmatch = ["TODO"]\n')
    n = 0
    for r in reviews:
        if r.get("commit_id") != head or not r.get("body"):
            continue
        for item in body_findings(r["body"]):
            n += 1
            print("# " + item.replace("\n", "\n# "))
            print(f'[[case.expect]]\nid = "r{r["id"]}-{n}"\nmatch = ["TODO"]\n')
        if "Outside diff range" in r["body"]:
            print("# The review body has 'Outside diff range' comments: read them in the PR and add expects by hand.")
    return 0


def body_findings(body: str) -> list[str]:
    """Findings listed in the review body's fix prompt block: '- <severity>: <text>' items
    under a '... findings:' heading (architecture findings, outside-diff findings)."""
    out = []
    for block in re.findall(r"```\n(.*?)```", body, flags=re.S):
        if "findings:" not in block:
            continue
        cur = None
        for line in block.splitlines():
            m = re.match(r"- (critical|major|minor|nitpick|trivial|info)\b:?\s*(.*)", line.strip(), re.I)
            if m:
                cur = f"[{m.group(1).lower()}] {m.group(2)}"
                out.append(cur)
            elif cur is not None and line.strip() and not line.strip().endswith("findings:") and not line.startswith(("After applying", "review.")):
                out[-1] += " " + line.strip()
            else:
                cur = None
    return out


if __name__ == "__main__":
    sys.exit(main())
