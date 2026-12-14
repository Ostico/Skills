# local-review

Reviews a branch before it is pushed, with a fixed pipeline modeled on CodeRabbit's: clone into a
sandbox, run the linters, compress the context, plan narrow tasks, investigate each task with
read-only tools, and keep only the findings a judge can ground in the code. Each stage runs on the
cheapest tier that can do it: scripts (T0), Claude Haiku and Sonnet for the light work, Claude Opus
for planning, the hard lenses and judging (T2). A local model on Splash (T1) can take the light work
instead (`--t1 auto`): cheaper, but a run takes most of an hour.

The bugs it targets are the ones a line-by-line read misses: a decision moved from call time to
registration time, races and time-of-check to time-of-use gaps, side effects that stay when a later
step fails, and contract breaks. Every finding comes with a concrete scenario and `file:line`
evidence; a script checks every cited line and quote, and a finding without evidence is dropped.

- How to run it and how to read the report: [SKILL.md](SKILL.md)
- The design: [design.md](design.md)
- Build decisions: [plan.md](plan.md)

## Files

```
scripts/local_review.py      the orchestrator (Python 3.11+, standard library only)
scripts/eval.py              the evaluation harness
scripts/fetch_coderabbit.py  prints an eval case stub from a PR's CodeRabbit review
prompts/                     one file per stage and per lens
projects/example.toml        project config template (projects/<name>.toml stays local)
eval/cases.example.toml      eval case format (eval/cases.local.toml stays local)
```

Runs live in `~/.local/state/local-review/runs/`, the newest linked as `current`. Model calls are
cached in `~/.local/state/local-review/cache/`.

## Requirements

- `git`, `ast-grep` (optional; without it, cards use the hunk window instead of the enclosing
  function), `gh` (optional; reads the PR text and linked issues).
- `claude` (Claude Code CLI) logged in. Calls run as `claude -p --model <haiku|sonnet|opus>` with the user's
  settings, hooks and MCP servers turned off (`--setting-sources "" --strict-mcp-config`).
  `--bare` is not used because it accepts only an API key.
- For `--t1 auto` only: Splash and the scripts of the sibling `local-code-writer` skill (`splash_server.sh`,
  `gpu_turn.sh`; override the folder with `LCW=`).

## Evaluation

```bash
python3 scripts/fetch_coderabbit.py OWNER/REPO PR --repo /path/to/clone >> eval/cases.local.toml
# edit each expect: replace TODO with regexes a correct finding would contain
python3 scripts/eval.py run --only <case>       # costs Claude calls
python3 scripts/eval.py score eval/results/<stamp>.json
```

`run` reviews each case at the commit the reference reviewer saw and measures recall, Claude calls
and cost, local tokens and wall time. Mark each kept finding's `user_verdict` as `accept` or
`reject` in the result JSON, then `score` checks the targets: every golden case found, recall of
at least 60% on the regression set, at most one rejected finding per case. Tune the routing rules
(which lens goes to which tier, the escalation triggers) from these numbers, not from one run.
