# local-review: build plan

Status: built through step 5 of `design.md` "Build order". This file records the build decisions that
`design.md` leaves open, so the next agent does not have to guess them.

## Layout

```
local-review/
  SKILL.md                  when to use it, how to run it, how to read the report
  README.md                 what it is, for a human
  design.md                 the design (source of truth for the pipeline)
  plan.md                   this file
  scripts/local_review.py   the orchestrator (Python 3.13, standard library only)
  scripts/eval.py           the evaluation harness
  scripts/fetch_coderabbit.py  dumps the CodeRabbit comments of a PR, to build eval cases
  prompts/                  _guardrails.md, s2-card.md, s3-planner.md, s4-investigator.md,
                            s4-t1-tools.md, lens-<name>.md (9), s5-judge.md, s6-architecture.md,
                            s7-summary.md
  projects/example.toml     a config template; projects/<name>.toml stays local (.gitignore)
  eval/cases.example.toml   the case format; eval/cases.local.toml stays local (.gitignore)
```

The repo is public, so nothing in a tracked file names the projects the skill is measured on. Project
configs, eval cases and run logs (`references/findings.local.md`) are git-ignored.

## Decisions taken during the build

1. **Run directory.** `~/.local/state/local-review/runs/<date>-<time>-<repo>-<head7>/`, with
   `~/.local/state/local-review/current` linking to the newest run. `--run DIR` resumes a run;
   `--from-stage SN` reruns SN and every later stage, reading earlier stage files.
2. **Base.** The base is always `git merge-base <base-ref> <head>`. The base ref is `--base`, else
   `base` from the config, else the first of `origin/master`, `origin/main`, `master`, `main` that
   exists.
3. **Worktrees.** `git worktree add --detach` into `$RUN/base` and `$RUN/head`. They are made
   read-only for the user's checkout in the sense of the design: nothing writes to the user's working
   tree. Git records the worktrees under the user's `.git/worktrees`; `--clean` removes them (and
   `git worktree prune` runs). Dependency folders that git does not track (`vendor`,
   `node_modules`, or the `link` list in the config) are symlinked from the user's checkout, so the
   static tools can run. When the diff touches a lock file, the report warns that base runs with
   head's dependencies.
4. **Static results.** Two parsers: `phpstan-json` and `generic` (any `path:line` in the output).
   A message is kept when its line is a changed line of head, or when its (file, message) pair is
   new against base. Tests: when the command holds `{junit}`, the JUnit XML gives the failing test
   names, and the new failures are head's minus base's; otherwise only the exit codes are compared.
5. **Cards.** T0 groups the hunks of a file by enclosing function. The function span comes from
   ast-grep when the language has a grammar (`--inline-rules` with the function node kinds), else
   from the hunk window plus 30 lines. Call sites: `git grep -n -w <name>` in head, at most 15 per
   symbol.
6. **T1 tool loop.** Splash's tool-call support is not relied on. The T1 investigator speaks a JSON
   action protocol (`prompts/s4-t1-tools.md`): one action per reply, the orchestrator runs it and
   sends the result back, up to 12 actions.
7. **T2 calls.** `claude -p --model opus --output-format json --no-session-persistence
   --setting-sources "" --strict-mcp-config --json-schema <schema> --append-system-prompt <stage>`.
   `--bare` is not used: it accepts only `ANTHROPIC_API_KEY`, and fails with "Not logged in" on an
   OAuth login. The structured reply is `structured_output`; the cost is `total_cost_usd`.
   Investigators get `--tools Read,Grep,Glob,Bash,Write`, `--permission-mode dontAsk` and an
   allow list scoped by path, with `--add-dir $RUN/base` (decision 13).
8. **Report.** S7 renders every section from the stage files with a template (T0). T1 writes only
   the summary paragraph; when T1 is off or fails, the summary is a T0 count. The model never
   rewrites a finding.
9. **Cache.** Every model call is cached in `~/.local/state/local-review/cache/` by
   sha256(stage, model, prompt, schema). A rerun with the same inputs skips the call.
   `--no-cache` turns it off.
10. **GPU.** `gpu_turn.sh take --for splash --pid <our pid>` runs before the first T1 call, with a
    10 minute limit (`gpu_wait` in the config). On timeout the ticket is released and every T1 task
    of the run goes to T2; the report lists them. A Splash server the run started is stopped at the
    end (`splash_server.sh down --only-started`, with `LTW_STATE_DIR` set to local-review's state
    folder so the pid file is ours).
11. **Models (changed after the first golden run).** The first golden run put the light work on
    the local model: S2 took 4:48 for 20 cards and each local investigator 4 to 6 minutes, one at a
    time, so S4 alone needed about 50 minutes, while Opus investigators took 15 to 67 s each, in
    parallel, and Opus found the golden finding. The default is now all Claude (`--t1 off`): Haiku
    writes the cards (in `card_groups` parallel calls) and the S7 summary, Sonnet runs the lenses
    the planner marks T1 and escalates to Opus on low confidence or a failed evidence check, Opus
    does the rest. The local model stays as `--t1 auto`.
12. **Budget.** `--opus-budget-usd` (default 15) caps the whole run, all models together. Each Opus call gets the rest of
    the budget as `--max-budget-usd`; when it is spent, the remaining tasks are listed as not run.
    Parallel calls reserve their cap before they start, so together they never pass the budget.
13. **Permissions (changed after the code review).** A probe on 2026-12-14 showed that under
    `--permission-mode dontAsk` a bare `Read` or `Write` allow rule lets the model read or write any
    file on disk, outside the working folder too. The rules are now scoped: `Read(//<head>/**)` and
    `Read(//<base>/**)` (Grep and Glob follow them), `Edit(//<head>/<test dir>/**)` for each test
    folder that exists (Edit rules govern the Write tool), and `Bash(<test_one prefix>:*)`, the
    command words of `test_one` before its first flag. There is no git and no ast-grep for the
    Claude investigators: their flags (`--output`, `--no-index`, `--update-all`) can write or read
    anywhere; the diff and the commits are in the prompt. When `test_one` starts with a bare
    interpreter (`php`, `python`), no Bash rule is given and the report lists it. The T1 tools
    refuse the same git flags, absolute and `..` paths, and `write_test` outside a test folder.
14. **Evidence is read from the commits.** The evidence check reads each cited file with
    `git show <sha>:<file>`, not from the worktree, so a file an investigator wrote or changed during
    the review cannot back its own finding. A quote must hold at least 8 characters and a word.
15. **A security task in every run.** review-work drops its own security reviewer when local-review
    runs, so S3 guarantees at least one task under the security lens: a planned one past the task
    cap moves in, and when the planner made none, a sweep over the changed files is added
    (`ensure_security_task`). The lens covers the security reviewer's checklist: injection, auth
    bypass, secrets, crypto and transport, dependencies and lockfiles. A sweep returns one finding at
    most, so a diff with several security problems shows the worst one.

## Build order (from design.md) and state

1. S0, S1, S7 with T0 only. Tested on the golden repo.
2. T1 client with the GPU turn, plus S2 cards.
3. S3 planner and S4 investigators on both tiers, with escalation.
4. S5 evidence check and judge, S6 architecture pass.
5. Evaluation harness. Tuning the routing rules from its numbers needs runs on the regression set,
   which the user starts (it costs Opus calls): see README "Evaluation".
