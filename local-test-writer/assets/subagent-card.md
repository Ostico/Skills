# local-test-writer: subagent card (read this, not SKILL.md)

Status: Current (owner trial 2026-11-30). You run the RED step for one task phase and return a short result.
Read SKILL.md only when this card does not answer a question.

1. Per group (1-2 test files): copy `assets/brief-template.md` to the run folder and fill it, SHORT style: each test's
   exact name, one line of behaviour, the exact values, the helper to use, one existing test to copy. Names with an
   apostrophe go in double quotes. Write any new test double or helper yourself before the run.
2. Run (GPU go from the owner per run, given by the caller):
   `bash ~/.claude/skills/local-test-writer/scripts/run_aider_tests.sh --test-dir <dir> --brief <brief> --write <test file> --read <plan section>
   --read <sources> --fix-cmd '<prettier + eslint --fix on the test files>' --test-cmd '<only these tests, coverage off>'`
   Default backend: Muse Glimmer 1.5 30B on Splash (no --backend/--model/--num-ctx/--sampling/--edit-format needed; qwen4 on Splash, faster but less reliable:
   `--model ~/models/gguf/qwen4-35B-A3B-abl-ud/Qwen4-35B-A3B-abliterated-UD-Q4_K_XL-00001-of-00002.gguf`; Ollama fallback:
   `--backend ollama --model qwen4-35b-a3b-abl-ud:q4_k_xl`). For another one add
   `--backend <splash|ollama|openai> --model <model> --num-ctx <ctx> --sampling '<card values>'`.
   Never stop a run; never edit the repo while it runs. Take OUT from the `out:` line.
3. Read `OUT/report.md` and `OUT/tests.diff` only (not run.log unless a finding needs it). Fix in review: tsc, lint,
   wrong waits. Check each test is RED for the right reason (missing code, not a syntax or import error).
4. Append one dated entry to `references/findings.local.md` (brief lines, time, tokens, findings, review fixes).
5. Return only: per group `status, files, tests asked/written/RED, model s, tokens, review fixes (lines)`, plus doubts
   for the owner. No diffs, no logs.
