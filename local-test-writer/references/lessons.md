# Lessons

The distilled findings. `findings.local.md` (local, not in git) is the run log: append to it,
grep it, never read it whole.

## Models and backends

| Model | Backend | Speed | Verdict |
|---|---|---|---|
| inkling-2-mini, sampling temp 1 | Ollama | about 40 tok/s, 803-1208 s on a hard task | default: mutants caught 67% (mean of 3) on a two-file task; 1 run of 3 left a file empty |
| Qwen3.8-Flash-Next Q2, `-nothink` | ds4 | 24 tok/s, 2.5x the 27B | fast fallback: tests level with the 27B or better; 43% mutants (mean of 2) on the same task |
| Flash-Next `-reasoner` | ds4 | 8x slower | tests no better |
| qwen3.8:27b-q8_0, thinking off | Ollama | 9.6 tok/s | fallback |
| qwen3.6:27b-q8_0 | Ollama | thinking on 1289 s, off 363 s | same tests |
| qwen3.6:35b-a3b | Ollama | 275-362 s | 0 of 19 async tests, loose brief |
| qwen3-coder 30B Q4 | Ollama | 156 s | 2 of 6 usable |
| DeepSeek-V4-Flash Q2 | ds4 | | worse than the 27B, a repetition loop |

(findings 2026-11-01, 2026-11-02, 2026-11-04, 2026-11-28)

## aider vs pi

Review change, aider vs pi: PHP 0% vs 0% (once 0% vs 20%, style); TypeScript 2% vs 4%, 28% vs 59% (31% at 60 turns). pi won only where aider dropped its reply (66% vs 46%). (findings 2026-11-07) pi on PHP later: 0 to 2%, but 716 s against aider's 130-200 s; a 4-file run spent 36 of 41 turns reading given files. (findings 2026-11-10)

## Lessons not yet rules

The earlier ones are rules in SKILL.md, the brief template and languages.md (2026-11-13).
Step 6 adds a line here for each new one, with its findings date.

- A brief that gives nearly every assertion as code makes the run close to a copy of Claude's
  tests: Claude pays for the tests twice and the run says little about the model. Values, names
  and the one input that changes are facts the model cannot guess; whole assertion lines are
  not. Candidate rule: write an assertion as code only when its shape is the point (a wait, an
  order, an import). One run so far, no measured failure from fewer assertions as code; keep
  the rules on accepted cases as code and expected values as numbers (findings 2026-11-28).

## Open problems

- A reply with no edits: prose ending "Let me craft the edits", or "add these files to the chat". Seen with 56k-68k token prompts, 4 `--write` files, sources the plan says to change in `--read`. Try fewer files. (findings 2026-11-11, 2026-11-12)
- inkling with a full brief: the thinking drafted every test and its SEARCH blocks, then the answer announced the edits with no block (0 tests). The runner reports "no test added"; the draft in `run.log` is usable by hand. (findings 2026-11-28)
- A brief's `\uXXXX` comes back as the raw character; typographic quotes get normalised. The runner flags invisible characters only. (findings 2026-11-12)
- No stub run when the helpers import the new module. (findings 2026-11-10)
- Jest: a RED rejection with no `catch` crashes the worker; run the others with `-t`. (findings 2026-11-12)
