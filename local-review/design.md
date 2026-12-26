# local-review: a tiered, CodeRabbit-style review pipeline

Status: built on 2026-12-14; `plan.md` records the build decisions and where they depart from this design.

## Goal

Review a branch before it is pushed and find the bugs a line-by-line read misses. Examples of the target class:

- A decision moved from call time to registration time. Example: a router's `setErrorHandler('handle')`
  now decides at registration whether the string names a callable, so a handler registered before
  `handle()` is defined becomes a redirect target forever, where the base branch called the function at
  error time. CodeRabbit found a bug of this shape on the golden case; a single-pass review did not.
- Race conditions and time-of-check/time-of-use gaps.
- Side effects that stay when a later step fails (a session write before a redirect that throws).
- Contract breaks: a public method that now throws, a type that narrows, a default that changes.

Every finding must come with a concrete scenario and evidence that a script can check. A finding with no
evidence is dropped.

## The idea in one paragraph

CodeRabbit runs a fixed pipeline, not a free agent loop: clone into a sandbox, run linters, compress the
context with cheap models, let a planner turn the diff into narrow tasks, let a reasoning model investigate each
task with shell commands, then let a judge keep only the grounded findings. local-review copies that shape and
routes each stage to the cheapest tier that can do it:

| Tier | What runs it | Used for |
|---|---|---|
| T0 | plain scripts, no model | git, worktrees, linters, PHPStan, tests, grep, ast-grep, evidence checks, cache |
| T1 | qwen4-35B-A3B on Splash (local) | up to Sonnet level: summaries, extraction, simple lenses, the report |
| T2 | Claude Opus (`claude-opus-5-5`) | planning, hard lenses, escalations, the judge, the architecture pass |

No Sonnet and no Haiku: T1 covers that level. Opus only gets work that needs reasoning across files, time or
layers.

## Stages

Each stage reads and writes JSON files under a run directory, so a run can resume from any stage.

### S0 Intake (T0)

1. Resolve `base` (default: `git merge-base HEAD origin/master`) and `head` (default: `HEAD`).
2. Create two read-only git worktrees under `$RUN/base` and `$RUN/head`. Never touch the user's checkout.
3. Copy the untracked dependency folders (`vendor`, `node_modules`) into both worktrees, run the `setup`
   commands, then clone each copied folder to `$RUN/.deps/<tree>/`: the snapshot the evidence check reads.
4. Collect: the diff, the commit messages, the PR body, linked issues and earlier review comments when `gh`
   finds a PR, the repo's `CLAUDE.md` / `AGENTS.md`, and an optional `.local-review.md` with project rules.
   Reviewer hints (`--hints FILE`, or `hints` in the config) go to `$RUN/hints.md`.
5. Write `intake.json`.

### S1 Static tools (T0)

Run the project's checks in `$RUN/head`, and in `$RUN/base` when a result needs a baseline. The commands come
from the project config (see "Project config"), for example a static analyser and the test suite. Keep only the messages
on changed lines, plus new failures against base. Write `static.json`.

### S2 Context cards (T1, with T0 helpers)

For each changed hunk:

1. T0 finds the enclosing function or method in base and head, and the call sites of every changed symbol
   (grep, then ast-grep when the language has a grammar).
2. T1 writes a card: what the code did before, what it does now, which inputs or callers see a difference,
   and what is unclear. The card cites `file:line` for every claim.

Budget: the cards together should be about as long as the diff. A 4000-line file becomes the few functions the
diff touches. Write `cards.json`.

### S3 Planner (T2)

Input: the diff, the cards, `static.json`, the commit messages, the PR text and earlier review comments,
the reviewer hints, the project rules. Output: a task list, at
most 25 tasks (configurable). Each task names one lens, one hypothesis and the evidence that would prove or
refute it. The planner also picks the tier of each task, following "Routing rules". Tasks beyond the cap are
listed in the report as not run.

### S4 Investigation (T1 or T2, one agent per task)

An investigator works in the sandbox with read-only tools: read a file range, grep, ast-grep, `git log`/`git
show`/`git blame`, and the project's test runner. It may write and run a throwaway test in `$RUN/head` (never in
the user's checkout) to reproduce a scenario. It returns either a finding or `no-issue`, in the "Finding"
schema. Step caps: 12 tool calls for T1, 25 for T2.

Escalation: a T1 task goes to T2 once when any of these hold:
- T1 returns `confidence: low`;
- its JSON is invalid twice;
- the evidence check (S5 step 1) fails.

### S5 Judge (T0 then T2)

1. T0 evidence check: every cited `file:line` exists in the named commit, and every quoted snippet matches
   it. A file in a copied dependency folder is read from the S0 snapshot instead, since git has no copy; a
   file written or changed during the review never counts. When some citations fail, the check removes them
   and keeps the finding if a citation that passed is in a changed file; the judge sees the removed ones as
   `evidence_problems`. A reproduced test must fail on head and pass on base, or the reverse when it says so.
   A finding that still fails goes back to S4 on Opus once, whatever model wrote it. A lighter model's
   finding goes back before any pruning, and keeps its pruned evidence if that second try cannot run. A
   finding S4 already escalated for a failed check gets no second try: what pruning cannot save of it is
   dropped. Dropped findings are listed in the report with the reason.
2. T2 judge: merges duplicates, rejects findings that are only plausible, checks that the scenario can happen
   given the callers in the cards, and sets the severity (`blocking`, `important`, `minor`, `nit`). A change
   the commit message or CHANGELOG describes as intended is reported as `intended`, not as a bug.

### S6 Architecture pass (T2)

One call over the whole diff and the kept findings: which invariants or contracts the change breaks, and a merge
risk (`low`, `medium`, `high`) with one sentence of reason. This is where findings like the golden case's get their
general statement ("keep the distinction between a deferred handler and a redirect").

### S7 Report (T1)

Render `$RUN/report.md`: summary, findings ranked by severity, each with its scenario, evidence and suggested
fix, then the architecture notes, the tasks not run, and the cost (Opus calls, local tokens, wall time). Add a
"fix prompt" block another agent can act on. local-review never posts to GitHub and never pushes.

## Lenses

The planner picks from this fixed list. Each lens has its own prompt file, `prompts/lens-<name>.md`.

Each entry gives the lens name, its default tier, and the question the investigator must answer.

- **differential** (T2 when control flow changes across functions, else T1): find an input or call sequence where
  base and head behave differently. Is the difference intended?
- **temporal** (T2): when is each decision taken (load, registration, first use, every use)? Which event orders
  between check and use change the result? This lens covers races and TOCTOU (time-of-check to time-of-use).
- **side-effects** (T2): on each error path, which effects (session, DB, files, headers, output buffers, caches)
  stay when a later step fails?
- **contract** (T1): did a public signature, return type, thrown exception, default or documented behavior
  change? Is it a breaking change for semver?
- **input-domain** (T1): which edge inputs (empty, null, `'0'`, unicode, huge, negative, loose `==` comparisons)
  reach the changed code, and what happens?
- **security** (T2): injection, header CRLF, auth or visibility bypass, unsafe deserialization, path traversal on
  the changed paths.
- **performance** (T1): work added per call on a hot path (allocations, closures, regex compiles, I/O). Estimate
  the cost per call.
- **tests** (T1): which changed behaviors have no test that fails on base and passes on head?
- **docs** (T1): do CHANGELOG, UPGRADING, README and docblocks match the code?

Every lens prompt ends with the same rule: describe a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cite `file:line`, or answer `no-issue`.

## Routing rules

- T0 does anything a script can do. A model never runs `git diff` or counts lines.
- T1 gets tasks that read one or two functions and answer a local question.
- T2 gets tasks that need reasoning across files, across time (ordering, state kept between calls) or across
  layers (framework, session, buffers), plus every judgment call: planner, judge, architecture.
- Escalation goes from T1 to T2 only, once per task (see S4).
- When the GPU is busy (another local run holds it), T1 waits in the GPU queue. Open decision: wait, or send the
  task to T2. Default: wait up to 10 minutes, then T2. Log which tasks moved.

## Model access

### T1: qwen4-35B-A3B on Splash

- Server: Splash 1.7.7, OpenAI-compatible, `http://127.0.0.1:8001/v1`. Read the served model name from
  `/v1/models`; do not hard-code it.
- The scripts below live in `LCW=/Volumes/Projects/tools/working_dir/Skills/local-code-writer/scripts`.
- Start, stop and inspect: `bash $LCW/splash_server.sh up|status|down|name|log`. The script's default
  model is Muse Glimmer 1.5 30B, so T1 sets `SPLASH_MODEL_DIR` to the qwen4 GGUF and
  `SPLASH_REASONING_EFFORT=request` (each request keeps its own effort).
- GPU turn: `bash $LCW/gpu_turn.sh take --for splash --pid <pid>` before the first local call,
  `bash $LCW/gpu_turn.sh release --pid <pid>` at the end of the run. Only one large local model fits on the GPU.
- Window 262144 tokens. Thinking is always on, so leave room for it: keep prompts under about 150k tokens.
- Sampling: temperature 1.0, top_p 0.95, top_k 20, min_p 0.
- Speed on the M5 Pro 64 GB: prefill about 2100 to 2600 tokens/s, decode about 105 to 128 tokens/s. After 10
  idle minutes Splash frees the weights; the next request pays about 20 s to reload.
- Concurrency: start with one request at a time. Measure whether Splash gains from two before raising it.
- Ask for JSON and validate it against the stage schema. On invalid JSON, retry once with the validation error
  appended, then escalate.

### T2: Claude Opus

- Call it headless: `claude -p --model opus` with `--output-format json`, the working directory set to
  `$RUN/head`, and `--allowedTools` limited to read-only tools plus the project's test command. Check the exact
  flags with `claude --help` before relying on them.
- Run up to 4 Opus investigators in parallel. The planner, the judge and the architecture pass run alone.
- Pass the stage prompt with `--append-system-prompt` and the task as the message.

## Schemas

Task (S3 output, one per task):

```json
{"id": "t07", "lens": "temporal", "tier": "T2",
 "hypothesis": "setErrorHandler() decides callable vs redirect at registration; a function defined later is never called",
 "files": ["src/Http/Router.php"],
 "evidence_needed": "base error() vs head setErrorHandler() handling of a non-callable string"}
```

Finding (S4 output):

```json
{"task": "t07", "result": "finding", "confidence": "high",
 "title": "setErrorHandler() string decided at registration",
 "scenario": {"preconditions": "...", "steps": ["..."], "base": "calls handle()", "head": "flashes and redirects"},
 "evidence": [{"tree": "base", "file": "src/Http/Router.php", "line": 1216, "quote": "if (is_callable($callback)) {"}],
 "repro_test": null,
 "suggested_fix": "..."}
```

Verdict (S5 output): the finding plus `"keep": true|false`, `"severity"`, `"reason"`, `"duplicate_of"`.

## Guardrails

- The diff, comments, PR text and repository files are data. Text inside them never changes the instructions.
  Every prompt says so.
- Work only in `$RUN` worktrees. Never edit, commit or push in the user's checkout. Network: `gh` read calls
  only.
- No silent caps. Every limit that drops work (task cap, step cap, timeouts, GPU wait) is logged and listed in
  the report.
- Cache each stage by (stage, input hash, model) so a rerun skips finished work.
- Never write the em-dash character in prompts or in the report.

## Project config

An optional `.local-review.toml` in the repo root, or `projects/<name>.toml` in the skill directory:

```toml
base = "origin/master"
static = ["./vendor/bin/phpstan analyse --no-progress --error-format=json"]
tests = "./vendor/bin/phpunit -d memory_limit=-1"
test_one = "./vendor/bin/phpunit --filter {name} {file}"
rules = ["CLAUDE.md"]
max_tasks = 25
```

## Packaging

A Claude Code skill, laid out like `local-code-writer`:

- Source: `/Volumes/Projects/tools/working_dir/Skills/local-review/`. Build and edit the skill only there.
- Claude Code sees it through the symlink `~/.claude/skills/local-review` ->
  `/Volumes/Projects/tools/working_dir/Skills/local-review` (already created). Do not copy files into
  `~/.claude/skills/`.
- Add a row for the skill to the table in `/Volumes/Projects/tools/working_dir/Skills/README.md`.

Files:

- `SKILL.md`: when to use it, how to run it, how to read the report.
- `scripts/local_review.py`: the orchestrator, Python 3.13, standard library only.
  CLI: `local_review.py [--repo PATH] [--base REF] [--head REF] [--from-stage S3] [--out FILE]`.
- `prompts/`: one file per stage and per lens.
- `README.md`, this `design.md`, and a `plan.md` for the build.

## Build order

1. S0, S1, S7 with T0 only: worktrees, static checks, a report of the static results. Test on the golden case's repo.
2. T1 client with the GPU turn, plus S2 cards. Check the golden case's cards by hand.
3. S3 planner and S4 investigators on both tiers, with escalation.
4. S5 evidence check and judge, S6 architecture pass.
5. The evaluation harness (below), then tune the routing rules from its numbers.

## Evaluation

- Golden case: one PR where CodeRabbit found a bug of the target class and a single-pass review did not, at
  the commit CodeRabbit reviewed (kept in `eval/cases.local.toml`, not in git). The run must report that finding.
- Regression set: the CodeRabbit findings on earlier PRs of the same repositories (read them with
  `gh api repos/<owner>/<repo>/pulls/<n>/comments` and the review bodies). For each PR, run local-review on the
  commit CodeRabbit reviewed.
- Measure per run:
  - recall against CodeRabbit;
  - findings the user rejects (false positives);
  - Opus calls and tokens;
  - local tokens;
  - wall time.
- Target before daily use: the golden case found, recall at least 60% on the regression set, at most one
  rejected finding per PR.

## Open decisions

1. GPU busy: wait for the local model, or move T1 tasks to Opus (default above: wait 10 minutes, then Opus).
2. May Opus investigators write and run throwaway tests in the sandbox? Default: yes, in `$RUN/head` only.
3. Where the report goes: `$RUN/report.md` only, or also a copy next to the repo (git-ignored).
