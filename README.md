# Skills

![Skills](https://tallyviews.ostico.dev/c/R9ZLLKNCQVOWmTzm)

A personal collection of **agent skills** — reusable, prompt-level workflows that an AI coding agent loads on demand instead of improvising.

Each skill is a directory whose entry point is `SKILL.md`. There is no build step and no runtime: the agent reads that file and follows it. Most skills stop there. Where one needs more than fits in a single readable file it splits — `references/` for detail loaded only at the step that needs it, `assets/` for templates the agent copies, `scripts/` for the one job better done deterministically than by prompt. `manual-qa-plan`, `changelog`, and `beta-tester` are the skills here with that structure.

Most of them describe an *orchestration* — which sub-agents to spawn, what each one is told, how their output is schema-constrained, and how the results get merged into one verdict or one plan. These lean hard on **parallel, adversarial, multi-agent structure**: several independent reviewers instead of one, hostile framing instead of polite framing, structured output instead of prose. That is the thesis behind them — one agent reviewing its own work rationalizes; three blind agents attacking from orthogonal angles do not.

The rest are single-pass discipline: no sub-agents, just a tight instruction set that constrains how the agent answers.

Primary target harness is **Claude Code** (with [oh-my-claudecode](https://github.com/Yeachan-Heo/oh-my-claudecode) agent types available), but the format is portable — `SKILL.md` with YAML frontmatter is understood by OpenCode, Codex CLI, Gemini CLI, and GitHub Copilot CLI with minor path differences.

## Credits

Several of these skills are **direct ports of [oh-my-openagent](https://github.com/code-yeongyu/oh-my-openagent)** by [@code-yeongyu](https://github.com/code-yeongyu) — a genuinely great plugin on a genuinely great harness. The Prometheus planning persona, the Momus and Oracle reviewer roles, the delegation-category model, and the "hostile agents tear apart your plan" pattern all originate there. Full credit upstream; the work here is adaptation to Claude Code's tool surface, not invention.

Where a skill below is a port, it says so.

## Skills

| Skill | What it does | Origin |
| --- | --- | --- |
| [`parallel-planning/`](parallel-planning/SKILL.md) | **Prometheus** — strategic planning consultant. Socratic interview, codebase exploration, Critic gap analysis, optional Momus high-accuracy review. Produces a *decision-complete* work plan: zero judgment calls left for the implementer. Refuses to write code. | Port of oh-my-openagent's Prometheus / `/start-work` |
| [`plan-adversarial-review/`](plan-adversarial-review/SKILL.md) | Red-teams a plan before implementation. Three blind refuters (correctness, security, feasibility) attack it in parallel under a hostile prior — "looks fine" counts as a failed review — then one synthesis judge dedupes, ranks by blast radius × likelihood, and issues `GO` / `GO WITH CHANGES` / `NO-GO`. | Original |
| [`review-work/`](review-work/SKILL.md) | Reviews *completed* work with 5 parallel specialists: goal verification, hands-on QA execution, code quality, security audit, context mining (git history, GitHub issues/PRs, Slack/Notion). All 5 must PASS; one FAIL fails the review. | Port of oh-my-openagent |
| [`manual-qa-plan/`](manual-qa-plan/SKILL.md) | Writes a manual test plan document for a base-commit-to-HEAD range. A tester follows it against the running app without reading code: steps, expected result, and — where behaviour changed — before versus now. No changed file may be skipped: each gets a test case, a "not user-visible" note with a reason, or an open question. `collect_changes.sh` sorts the diff by risk; `verify_coverage.sh` checks nothing was left out before hand-off. | Original |
| [`beta-tester/`](beta-tester/SKILL.md) | Actually *executes* a testing task against a running application — a real browser for UI surfaces, real HTTP requests for an API, never a simulation. Scopes a bounded checklist, walks the happy path, then deliberately tries to break it, severity-scores each confirmed bug (`IMPACT × REPRODUCIBILITY × SURFACE` with security/data-loss/regression floors), and writes the regression test in whatever harness the project actually runs. Fail-fast: asks for the target URL and a source of truth up front instead of pre-flighting the environment. Authors and runs API requests on the fly with `bruno-mcp` when no collection exists yet. | Original |
| [`changelog/`](changelog/SKILL.md) | Writes the changelog for a tag-, branch-, or commit-to-HEAD range, in emoji-headed markdown sections. Every commit must land in an entry, under Internal as user-invisible, or on an open-questions list — none may be silently dropped, and each one that stays is rewritten from what the author did to the code into what changed for the reader. `collect_commits.sh` groups the range by conventional-commit type and isolates the breaking and unprefixed commits that need reading by hand. | Original |
| [`explain-plainly/`](explain-plainly/SKILL.md) | Unpacks something already on the table that was stated in two words or dense jargon — a terse finding, a review comment, an error label. Quote it, read what it points at, replace the jargon, then size the real impact. "Nothing breaks in practice, because…" is an allowed verdict. Single pass, no sub-agents. | Original |
| [`speak-simple/`](speak-simple/SKILL.md) | Sets the style of a document, note or task the agent is asked to write: short sentences in connected prose, plain words, active voice, direct statements with no contrastive constructions, no emojis and no em-dashes, every term explained on first use, and a small concrete example wherever an idea is abstract. Adds a skeleton per request type (findings and fixes, how something works, a discovery to remember, a problem ticket) and a re-read checklist before saving. Called by adding `/speak-simple` to the writing request. Single pass, no sub-agents. | Original |
| [`vdp-report-triage/`](vdp-report-triage/SKILL.md) | Processes vulnerability-disclosure reports kept as Asana tasks, in three passes that each stop for approval: **rename** (one `<Vuln type> – <endpoint> <impact>` title per report, dry-run CSV first), **dedup** (earliest report wins, later ones rejected as already reported), **triage** in batches of 5 (each claim checked against the code; verdicts approved before any write; a report filed before its fix reached production is valid). An explicit "auto" request skips the stops but writes only high-confidence items and holds the rest for review. Asks for the workspace/project/section before starting, acts only on open tasks, and writes nothing but the title, three status badges and new comments — never the description, attachments, completion or board. | Original |
| [`learn-changes/`](learn-changes/SKILL.md) | Teaches a person the change until they can defend it unaided. Stage-gated: they restate first, a checklist file records what is *proven* rather than what was covered, and each stage ends in an `AskUserQuestion` quiz whose distractors are real misconceptions. A wrong answer is treated as a diagnosis and re-tested from another angle. Ends only when every box is ticked. | Original |
| [`local-test-writer/`](local-test-writer/SKILL.md) | Hands the RED step of a planned task to a local model (Ollama through aider) and makes rule-breaking harmless: `ctx_budget.py` sizes the context window from the memory in use, `make_ctx_variant.sh` pins it without losing the chat format, and `run_aider_tests.sh` runs the model with no commits or shell access, undoes every edit outside the named test files, flags placeholder tests and runs them. The orchestrating agent reviews every line before the tests count; `references/findings.local.md`, kept out of git, holds the measured runs. | Original |
| [`local-review/`](local-review/SKILL.md) | Reviews a branch before it is pushed with a fixed, CodeRabbit-style pipeline routed by cost: scripts build base and head worktrees and run the static checks and tests (T0); Claude Haiku writes context cards, Sonnet runs the light lenses and escalates to Opus, and Opus plans narrow tasks per lens (temporal, side-effects, contract, security...), takes the hard ones, judges every finding and writes the architecture notes. A local model on Splash can take the light work instead (`--t1 auto`). A finding needs a concrete scenario and `file:line` evidence that a script checks against the files; anything without it is dropped. Never posts, never pushes. `eval.py` measures recall against CodeRabbit's reviews. | Original |

Four of them compose into a pipeline. Both gates can send the work backwards, which is the part worth
reading off the diagram:

```mermaid
flowchart TD
    subgraph PP["parallel-planning"]
        PLAN["interview, explore,<br/>Critic gap analysis"]
        MOMUS["Momus:<br/>can it be executed?"]
        PLAN --> MOMUS
        MOMUS -->|"ITERATE (max 2)"| PLAN
    end

    MOMUS -->|OKAY| PAR["plan-adversarial-review:<br/>should it be built this way?"]
    PAR -->|"NO-GO"| PLAN
    PAR -->|"GO / GO WITH CHANGES"| IMPL["implement"]
    IMPL --> RW["review-work:<br/>do all 5 reviewers pass?"]
    RW -->|"FAIL"| IMPL
    RW -->|"PASS"| QA["manual-qa-plan:<br/>a person tests the running app"]
```

There are two plan gates, tuned in deliberately opposite directions, but only one of them is a skill you invoke. **Momus** lives inside `parallel-planning` as Phase 4 and asks *can a developer start on this* — approving by default, catching a dead file reference or a task with no entry point. `plan-adversarial-review` asks *should this be built this way* and treats a clean result as a non-functioning review, catching an approach that only falls over once the code exists.

Momus is not a separate skill because its value depends on the loop around it. It earns its cost when the plan goes straight to an executor with nobody reading it in between, which is exactly `parallel-planning`'s "Start Work" handoff — and its `ITERATE` verdict only means something where an auto-fix round exists to consume it. In front of a human approval step, an approve-by-default reviewer is a weaker gate than the person already reading the plan.

Three sit outside that flow. `explain-plainly` is for any point where an output is too compressed to act on, including the findings the other skills produce. `learn-changes` runs after the work exists and is aimed at the person rather than the code: the reviewers above decide whether a change is *correct*, it decides whether whoever now owns it can *maintain* it. `changelog` runs last, on the same kind of range `manual-qa-plan` reads, but points the other way — that one writes for a tester who is about to exercise the change, this one writes for whoever has to live with it once it ships.

`vdp-report-triage` is not about a change at all: it works an incoming security-report queue. It still uses the code as its source of truth, since a report is judged by reading the route and its validators, and by comparing the report's date with the fix commit's date.

## Agents

One directory ships a Claude Code sub-agent instead of a skill, because its work (cloning repos, paging through issues, fetching docs) produces output the caller should never have to hold in context, and because several of it should run in parallel.

| Agent | What it does | Origin |
|---|---|---|
| [`librarian/`](librarian/README.md) | Read-only research on external open-source code. Classifies the question (conceptual, implementation, history, comprehensive), clones the library at a pinned commit, reads the version-correct docs and the issue/PR history, and cites every code claim with a SHA permalink. Use it to see how a library really works, or to vet a candidate dependency before adopting it. | Port of oh-my-openagent's Librarian |

## Design conventions

Recurring patterns in these files, worth keeping if you add more:

- **Frontmatter is the trigger surface.** The `description` decides whether the agent finds the skill at all, so write it as *when to use this*, not *what this is*, and fold the user's likely phrasings into it. Some skills here also carry a separate `triggers` list; `explain-plainly`, `manual-qa-plan`, and `learn-changes` keep to `name` + `description` only, which is what Anthropic's own skill validator expects.
- **Match the reviewer's prior to the cost of being wrong.** A gate's default verdict is a design parameter, not an accident. Momus, inside `parallel-planning`, approves unless blocked and caps itself at 3 issues, because over-rejecting a cheap plan costs more than it saves; `plan-adversarial-review` refuses to accept a clean result at all. Pick the prior from the blast radius, and have the skill state which prior it has chosen so it cannot quietly drift to the other one.
- **Independence before synthesis.** Reviewers never see each other's output until a separate synthesis pass. That blindness is the mechanism, not an implementation detail.
- **Schema-constrain sub-agent output.** JSON Schema with `minLength` guards on evidence fields. This defeats two real failure modes: placeholder submissions (`"evidence": "e"`) that terminate an agent while discarding its actual analysis, and suppressed low-confidence findings.
- **Distinguish "clean" from "did not run."** A reviewer returning zero findings *and* an empty "attacks I tried" list is non-functioning, not satisfied. Skills here check for that explicitly and withhold approval on unreviewed dimensions.
- **Record what survived.** Every adversarial skill requires a `triedButSound` / verified-OK list — the attacks actually attempted that the work withstood. Without it, a pass is unfalsifiable.
- **Account for everything, or say why not.** `manual-qa-plan` requires every changed file to appear in its output even when the entry is "not user-visible, because…". Silent omission is what makes a generated document untrustworthy: the reader cannot tell a considered skip from a miss.
- **Progressive disclosure over one long file.** Keep `SKILL.md` to the workflow and push detail into `references/` that the agent reads at the step needing it. A step that must be exact and repeatable belongs in `scripts/` rather than in prose — deterministic collection is cheaper and more reliable than asking the model to re-derive a set of `git` invocations each time.
- **Verify before delivering, and say what was verified.** Skills here end with an explicit checklist and require the agent to state which of those checks it actually ran when handing the work over.
- **Harness compatibility table at the top.** When a skill originates on another harness, map the tool names explicitly (`task` → `Agent`, `background_output` → the completion notification) and list separately the upstream tools that have no equivalent and must simply not be called (`spawn_agent`, `wait_agent`, `call_omo_agent`, `team_*`). Then fix whatever further down the file contradicts the mapping. Do not add a rule about which half wins: a reader who has to adjudicate between two live instructions will sometimes pick the wrong one, and the losing half stays in the file waiting to be followed.

## Installing

There is no installer. Skills are loaded from a directory the harness scans, so copy or symlink them:

```bash
# Claude Code — user scope (available in every project)
ln -s "$PWD/parallel-planning"        ~/.claude/skills/parallel-planning
ln -s "$PWD/plan-adversarial-review"  ~/.claude/skills/plan-adversarial-review
ln -s "$PWD/review-work"              ~/.claude/skills/review-work
ln -s "$PWD/manual-qa-plan"           ~/.claude/skills/manual-qa-plan
ln -s "$PWD/explain-plainly"          ~/.claude/skills/explain-plainly
ln -s "$PWD/speak-simple"           ~/.claude/skills/speak-simple
ln -s "$PWD/learn-changes"            ~/.claude/skills/learn-changes
ln -s "$PWD/changelog"                ~/.claude/skills/changelog
ln -s "$PWD/beta-tester"              ~/.claude/skills/beta-tester
ln -s "$PWD/vdp-report-triage"        ~/.claude/skills/vdp-report-triage

# librarian is an agent, not a skill: link its definition file into agents/
mkdir -p ~/.claude/agents
ln -s "$PWD/librarian/agent.md"       ~/.claude/agents/librarian.md
# ...and its two MCP dependencies (see librarian/README.md#dependencies)
claude mcp add -s user --transport http context7 https://mcp.context7.com/mcp
claude mcp add -s user --transport http grep     https://mcp.grep.app

# Claude Code — project scope
ln -s "$PWD/review-work" /path/to/project/.claude/skills/review-work
```

Other harnesses use the same layout under a different root: `.opencode/skills/` for OpenCode, `skills/` inside an extension for Gemini CLI, `~/.copilot/installed-plugins/` for Copilot.

Symlinking (rather than copying) means editing a skill here updates it everywhere immediately.

Symlink the skill *directory*, never just its `SKILL.md` — `manual-qa-plan`, `changelog`, and `beta-tester` resolve `references/`, `assets/`, and `scripts/` relative to their own directory, so a bare file symlink loses them.

A newly installed skill is **not** visible to sessions that are already running — the skill list is built at session start and there is no reload. To use one immediately, tell the running agent `Read <path>/SKILL.md and follow it for this: …`; sessions started afterwards pick it up on their own.

## Known gaps

All nine skills now carry YAML frontmatter whose `name` matches its directory. No upstream call site remains: `task(`, `background_output(`, `category=` and `load_skills=` survive only as rows in the mapping tables and in the do-not-call lists, while `subagent_type="oracle"` and the backslash-escaped backticks are genuinely at zero. What remains:

- **Momus only accepts a plan at `.omc/plans/*.md`.** Its input rule rejects anything else, so it reviews what `parallel-planning` wrote and nothing else. That is deliberate now that it lives inside the loop, but it does mean the gate cannot be pointed at a plan from elsewhere. If you ever want that, add a lenient mode to `plan-adversarial-review`, which already resolves a path, a file, or inline text.
- **`review-work` now fans out with `Workflow`, and falls back to `Agent` only without a multi-agent opt-in.** That fallback keeps the original defect: an `Agent` subagent cannot inherit a `[1m]` session model at any tier, so each reviewer gets a standard window while the orchestrator may have 1M, and the call has no `effort` parameter either. Running the skill on this repo's own changes killed two of five reviewers on context exhaustion for exactly that reason. On the `Workflow` path both are fixed — `agent()` inherits the resolved session model and accepts `effort` — but the inheritance is documented behaviour that has not yet been measured end to end here, so confirm a reviewer really gets the larger window before trusting the path on a big changeset. The skill states which transport ran, because the two do not review to the same depth.
- **The upstream QA agent's browser capability has no equivalent.** It loaded `playwright` and `dev-browser`; the substitute, `oh-my-claudecode:qa-tester`, drives interactive CLI sessions over tmux. For a browser-based application that agent cannot actually execute the QA it is asked for.
- **`manual-qa-plan/scripts/collect_changes.sh` has not been exercised beyond this repository.** Its risk-flag heuristics are path-pattern based, so on an unfamiliar layout expect most files to land in **Uncategorised** and to need reading by hand.
- **Subagents cannot inherit a `[1m]` session model.** Every `Agent` call in these skills now passes an explicit `model` tier alias, because without one the call is denied when the session model carries that suffix. Keep that in mind when adding new calls.
