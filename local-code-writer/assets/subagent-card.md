# local-code-writer: subagent card (read this, not SKILL.md)

Status: Current (owner trial 2026-11-30). You run the GREEN step for one task phase and return a short result.
Read SKILL.md only when this card does not answer a question.

1. Groups: 1-2 source files each, in import order. A group of about 60 lines or fewer: write it yourself, no run.
2. Per group: copy `assets/brief-template.md` and fill it. Per function: signature, one line of purpose, numbered steps
   in words, exact messages. Never function bodies (the brief's code blocks hold only signatures, types, strings).
3. Run (GPU go from the owner per run, given by the caller), with the loop on:
   `bash ~/.claude/skills/local-code-writer/scripts/run_green.sh --iterate 5 --brief <brief> --write <source> --read <plan section> --read <tests> --read <imports>
   --fix-cmd '<prettier + eslint --fix on the sources>' --test-cmd '<group tests + tsc + eslint, coverage off>'
   --test-dir <dir>`
   Default backend: Muse Glimmer 1.5 30B on Splash (no --backend/--model/--num-ctx/--sampling/--edit-format needed; qwen4 on Splash, faster but less reliable:
   `--model ~/models/gguf/qwen4-35B-A3B-abl-ud/Qwen4-35B-A3B-abliterated-UD-Q4_K_XL-00001-of-00002.gguf`; Ollama fallback:
   `--backend ollama --model qwen4-35b-a3b-abl-ud:q4_k_xl`). For another one add
   `--backend <splash|ollama|openai> --model <model> --num-ctx <ctx>`. The test-cmd must write nothing inside the repo. Never stop a run; never edit the repo while it runs.
4. Read `OUT/report.md` and `OUT/code.diff` only. Then run the group's tests, tsc and lint yourself. Fix small issues;
   a large failure (several files, wrong logic): stop and report it, do not rewrite.
5. Append one dated entry to `references/findings.local.md` (brief lines, time, tokens, iterate replies, cap reached, fixes).
6. Return only: per group `status, files (+/-), tests passing, model s, tokens, iterate used, review fixes (lines)`,
   plus doubts for the owner. No diffs, no logs.
