# Lessons

The measured lessons, short. `findings.local.md` (local, not in git) holds the runs behind
them; grep it by date.

## Reasoners on three benchmark GREEN tasks (findings 2026-11-28)

One run each; tests green of the visible ones, then of the tests hidden from the brief. Full
brief: Claude's brief and plan. Vague brief: the same plan with a short, hasty human request.

| Model | Brief | Small (7 + 3) | Medium (18 + 8) | Large, 350 lines (27 + 12) |
|---|---|---|---|---|
| inkling-2-mini, Ollama, temp 1 | full | 7, 3 (671 s) | 18, 8 (1292 s) | 10, 6 (2513 s) |
| inkling-2-mini, Ollama, temp 1 | vague | 6, 3 (721 s) | 18, 8 (1208 s) | 0: announced the work, no edit |
| Flash-Next `-reasoner`, ds4 | full | 0: thinking loop | 1, 0: thinking loop | 0: thinking loop |
| Flash-Next `-reasoner`, ds4 | vague | 1, 1 (612 s) | 18, 7 (990 s) | 0: no edit |

inkling has been the default reasoner since these runs. Without "answer now, in this one reply", a vague brief
can get only an announcement of the work. Greedy decoding (aider's temperature 0) made inkling
loop on all three tasks: `--sampling` is required.

## Code runs of the reasoner (ds4 `qwen3.8-flash-next-reasoner`, window 131072, aider)

| Plan given to the model | Files | Time | Received | Result |
|---|---|---|---|---|
| signatures and call order per file | 2 | 352 s | 6.4k | 6 small fixes |
| same, 4 files new | 6 | 2344 s | 52k | 8 small fixes |
| same | 2 | 1827 s | 39k | 13 small fixes; one logic fix, a race in the plan |
| narrow review-fix brief | 3 | 446 s | 6.1k | exactly the brief, green first time |
| narrow review-fix brief | 3 | 614 s | 10k | exactly the brief; one old test needed a change |
| refactor plus a new export, per file | 6 | 1199 s | 20k | 121 tests green first time |
| loose plan, stateful I/O module | 4 | 2646 s | 58k | green, but casts and type errors: rewritten |
| no per-file detail (PHP) | 1 | 1704 s | 38k | about 4k of code: not worth it |
| bodies already written as code | 9 | 3544 s | over the window | thinking looped; nothing applied |
| signatures, SQL and call order per file, greedy | 2 | 4080 s | 96k, stopped | thinking looped; nothing applied |
| the same brief, sampling on | 2 | 517 s | 9.4k | green first run: tsc, lint, 100% coverage, no fix |
| the same brief, sampling on, again | 2 | 422 s | 8.2k | green first run; 3 comment lines fixed |
| per-file edits as bullets, no bodies, sampling on | 2 | 507 s | 11.0k | green first run, no fix |
| per-file edits, one named type error, sampling on | 2 | 251 s | 4.8k | exactly the brief; the brief's check order was wrong |
| per-file edits with code fragments, sampling on | 2 | 850 s | 17.0k | green first run, no fix |

The rows above "the same brief, sampling on" ran greedy: aider sent temperature 0 until
2026-11-16, when the runner started to send sampling. That brief ran both ways: greedy looped
for 68 minutes, sampling on was green in under 9. The last four rows are the 4 groups of one
task, about 260 source lines, 34 minutes of GPU in all. Measure the greedy rows again with
sampling on.

## The per-file plan

The reasoner writes correct code when the brief gives, for each source file, the signatures and
the messages as code and the steps of each function in words. With a loose plan it reaches
green tests with code that Claude rewrites. With the function bodies in the brief, the run
copies them: writing that brief cost Claude about as many tokens as the code, and the result
says nothing about the model. In two runs of one task (findings 2026-11-28), a brief of 292
code lines gave a copy; a brief of signatures and numbered steps, about a quarter of the
tokens, gave correct code with no logic fix. That second file was smaller, so "steps are
enough" rests on one run. Run order matters: each run reads the files earlier runs wrote.

## Time

Time = received tokens / 18 per second (measured 14 to 24, prefill included). Received tokens
are about 10 times the tokens of the code: most of them are thinking.

## Lessons not yet rules

- A brief whose plan already gives every body as code, over 9 files: the thinking re-planned the
  same edits 33 times until the reply hit the window. Groups of 1 or 2 files avoid the file
  count; with bodies as code, the reasoner adds nothing (findings 2026-11-13).
- That loop, and the one of 2026-11-16 (a 224-line block 34 times, 68 minutes), ran greedy:
  aider sends temperature 0 when the model settings give no `use_temperature`, and ds4 obeys
  it. The runner's loop guard finds both in their `run.log`, and no other loop in 240 logs.
  Still open: does a brief with the call order spelled out cost thinking that one with
  signatures, messages and SQL only does not? Measure both at the same sampling
  (findings 2026-11-16).
- With sampling on, the code matched the brief in all 4 groups of a task. Every logic error
  that reached the code came from the brief (a check placed before the refusal it must follow)
  or from the Step 2 grep (a test that triggered the changed behaviour by its input, and named
  none of the changed names) (findings 2026-11-17).
- The guard counts only copies in a row. A first version counted three copies anywhere in the
  turn, and on 2026-11-17 it stopped a healthy run with sampling on in the middle of its
  answer: the thinking drafted the code, reviewed it, drafted it again, and the answer wrote it
  a third time. Copies far apart are a thinking reply's normal shape; a greedy loop puts each
  copy right after the one before (34 times on 2026-11-16).
- "Per file" means signatures, exact messages and the call order as numbered steps, never the function bodies: a brief whose code blocks read like the finished functions (292 code lines for a ~250-line change) costs Claude the tokens the run should save, and the run then measures transcription, not the model. Check the brief's code blocks before the run. (findings 2026-11-28)
- With `--iterate`, a failing test that is a RED gap (a test the plan's change breaks, which the model may not edit) sends the retry into a long thinking reply that never ends (38 minutes until killed, no report). Settle such tests before the run, and keep `--test-cmd` to tests the brief can turn green. When the runner is killed, the first reply is already in the files: review it, run the checks yourself. (findings 2026-12-01) In both stopped runs it was the first fix reply that spiralled (37 minutes; 3 minutes when stopped), never a third round with the same failing tests; the loop check saw no repeated block. `--fix-timeout` (600 s by default) now stops such a reply and writes the report.
- Briefs of signatures and numbered steps, with `--iterate 10`, gave green first replies in 5 of 5 groups of one 7-file task (130 to 1590 s); the cost was the thinking (about 10 times the code), not logic fixes. (findings 2026-12-01)
