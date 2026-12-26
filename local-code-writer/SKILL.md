---
name: local-code-writer
description: "Hand the GREEN step of a planned task to a local reasoning model (Muse Glimmer 1.5 30B on Splash by default, or qwen4-35B-A3B on Splash or Ollama, or inkling-2-mini on Ollama, or an MLX model on mlx_vlm, or ds4, driven by aider): the model writes the production code that turns the task's failing tests green, one small group of source files per run, inside a guard that keeps the tests read-only and undoes any edit outside the given files; Claude checks the plan's test coverage before and reviews each run after. Use when the RED tests of a planned task exist and the code is still to write, when asked to let a local or free model write production code, or to offload coding from Claude to Splash, Ollama, mlx_vlm or ds4. Not for writing tests, not for planning a task, and not for running the project's existing suite."
---

# Local code writer

A local reasoning model writes the GREEN step of a task: the production code that makes the
task's failing tests pass. Claude does the thinking around it. Before the runs, Claude checks
that the tests cover the whole plan and splits the task into small groups of files. After each
run, Claude checks the result. The code is most of a task's output tokens; on the local model
they cost GPU time only.

Terms:
- RED tests: the failing tests of a task, written before the code exists.
- reasoner: the local model with thinking on. The default is `Muse Glimmer 1.5 30B` on Splash; the
  alternatives are `qwen4-35B-A3B` on Splash or Ollama, `inkling-2-mini` on Ollama, an MLX model on mlx_vlm (a local
  OpenAI-compatible server for MLX models) and `qwen3.8-flash-next-reasoner` on the ds4 server.
- runner: `scripts/run_green.sh`. It runs aider (a coding agent) once, inside a guard. The
  guard undoes every edit outside the `--write` files and fails the run (exit 3) when the model
  edits any other file, a test file included.
- group: one or two source files written by one run.

Read `references/lessons.md` first: the measured lessons, in short.
`references/findings.local.md` is the run log behind them, one dated entry per run: never read
it whole; search it (`grep -n`) for one past run or for a lesson's evidence. It stays local
(`.gitignore` keeps it out of the repo) because it names the projects the runs were measured
on; the lessons and the rules never do.

## Start: show how to follow the runs

Every time this skill starts, your first message to the user contains this block, as it is:

```
Follow the local model while it runs:
  lmw-log            the latest run, live: stage, the reply as it streams, then the report
  lmw-log --path     the full path of the latest run's log
  lmw-log --list     past runs
  tail -f ~/.local/state/local-code-writer/current/run.log
```

When `command -v lmw-log` finds nothing, add the line that installs it (Step 1). With splash,
mlx or ds4, add the server's log too: the runner prints its path on the `Splash log:`, `mlx log:`
or `ds4 log:` line, or `bash ~/.claude/skills/local-code-writer/scripts/mlx_server.sh log`
(`splash_server.sh log`, `ds4_server.sh log`) finds it, whichever skill started the server. The
speed lines are only there (Splash: one `Done` line per request, with TTFT and tokens per second).

## Step 1: Prerequisites (once per machine)

Four backends (Splash, Ollama, ds4, mlx_vlm); say which one a run uses. With no `--backend`, the
runner picks splash when `--model` is not given or names a `.gguf` file, and ollama when it names
a model:
- **Splash with `Muse Glimmer 1.5 30B`** (the default: backend, model, window, thinking,
  sampling and edit format need no flag): AtomicChat's uncensored Q4_K_M GGUF (16.9 GB, one
  file), a dense 30B model, served by Splash 1.9.0 or later (`splash serve`) with speculative
  decoding through Meta's BF16 assistant draft model: the replies are the target model's, only
  faster (about 29% of the draft's proposals accepted on code). The server forces reasoning
  effort max (`SPLASH_REASONING_EFFORT` gives another); the runner sends num_ctx 393216 (the
  server's window), no sampling (Splash applies the family's 1.0 / 0.95 / 64, the model card's)
  and aider's whole edit format: asked for SEARCH/REPLACE blocks, qwen4 wrote new files whole
  and aider applied nothing (a model whose name holds `qwen4` or `muse-glimmer` gets whole, the
  others diff; `--edit-format` overrides it; Muse was measured with whole only). Thinking is the
  model's, so the runner refuses `--think`. Measured on the 64 GB Mac (M5 Pro), Splash 1.9.1:
  prefill 650 tokens per second at 1.4k tokens, 480 at 128k; decode 45 to 60 on code; 19 GB
  resident, 21 GB at 128k; about 90 s to start. On three benchmark tasks (two GREEN, one RED),
  two rounds each, it wrote 54% of qwen4's output tokens but took 1.55x as long; none of its 6
  runs broke (identical scores in both rounds, no tsc or eslint error).
- **Splash with `qwen4-35B-A3B`** (the faster alternative: `--model
  ~/models/gguf/qwen4-35B-A3B-abl-ud/Qwen4-35B-A3B-abliterated-UD-Q4_K_XL-00001-of-00002.gguf`):
  an abliterated build of Unsloth's dynamic UD-Q4_K_XL GGUF (34 GB, two shards),
  mixture-of-experts with 3B active parameters, with a DFlash2 draft trained on the original
  qwen4. The runner sends temperature 1.0, top_p 0.95, top_k 20, min_p 0 and the whole edit
  format. Decode 110 to 130 tokens per second; 25 GB resident; about 10 s to start. On the same
  tasks it broke 3 of 6 runs: logic that timed out (0 of 7), and once a reply that left out the
  fence closing the first file, so aider wrote both files into it and left the second empty (0
  of 18; with the fence put back, 18 of 18). Counting a rerun per broken run, Muse reached a
  good result in about 20% less time, and each broken run costs Claude a review.
- **Ollama with `qwen4-35B-A3B`** (the fallback: `--backend ollama --model
  qwen4-35b-a3b-abl-ud:q4_k_xl`): the same GGUF, at about half the speed of Splash and 8 GB more
  memory. The runner sends `--think true`, num_ctx 262144, the same sampling and the whole edit
  format. Measured on the 64 GB Mac: generation 57 tokens per second at a 1.4k-token prompt, 52
  at 64k, 42.6 at 250k; prefill about 820 to 1090 tokens per second; 34.6 GB resident at 64k,
  38 GB at 250k. An MLX 4-bit build of the same model on mlx_vlm fell to 35.7 and 15.5 tokens per
  second and peaked at 47 GB. To create it once, see local-test-writer's Step 2 (Ollama): two
  GGUF shards, a Modelfile with `RENDERER qwen4` and `PARSER qwen4`, then `ollama create`.
- **Ollama with `inkling-2-mini`** (the alternative): MLX, 20 GB, a mixture-of-experts model that
  reasons inside its own layers, so its thinking cannot be turned off. On three benchmark GREEN
  tasks it turned 7 of 7 and 18 of 18 tests green on the small and the medium one with
  Claude's brief, and 6 of 7 and 18 of 18 with a vague human one; on a 350-line task it
  reached 10 of 27.
- **ds4 with `qwen3.8-flash-next-reasoner`** (the alternative): the earlier code runs of this
  skill used it, but on the same three benchmark tasks with a full brief it looped on all
  three, even with Qwen's thinking sampling. Use it when Ollama cannot run inkling.
- **mlx_vlm with an MLX model** (`--backend mlx --model <folder>`; no default model).

For all:
- aider on Python 3.12 (3.13 crashes on `audioop`):
  `uv tool install --force --python 3.12 aider-chat`.
- The `lmw-log` command, to follow a run (one command for this skill and its test-writing
  twin): `bash ~/.claude/skills/local-code-writer/scripts/install_lmw_log.sh` (it links
  `~/.local/bin/lmw-log` to this skill's `scripts/follow_run.sh`).

mlx_vlm (only for `--backend mlx`; pass `--model <folder>` or set `MLX_MODEL`): `pip install
mlx-vlm` (measured with 0.8.3) gives `mlx_vlm.server`.
The runner starts and stops the server itself, once it has its GPU turn. By hand, from anywhere:

```bash
S=~/.claude/skills/local-code-writer/scripts
bash $S/mlx_server.sh up --model <folder>   # or MLX_MODEL=<folder>
bash $S/mlx_server.sh status
bash $S/mlx_server.sh down     # it holds about the weights' size until stopped
```

`up` starts `mlx_vlm.server --model <folder> --host 127.0.0.1 --port 8080 --max-tokens 262144
--enable-thinking --prefill-step-size 512` (port: `MLX_PORT`), logs to `~/.mlx-server/logs/` and waits until `/health` says the model is loaded. It
refuses while a ds4-server runs, while Ollama holds a model of 2 GB or more (unless
`--stop-ollama`), or while the port holds a server with another model.
- The server names a model by the folder it was started with, as an absolute path; the runner
  sends that path. A request naming any other model makes the server unload its own, so the
  runner checks `/health` first.
- Thinking is on at the server: the runner refuses `--think`. Without `--sampling` it sends
  temperature 1.0, top_p 0.95, top_k 20, min_p 0 (the model's generation_config).
- `--num-ctx` defaults to 262144 and only tells aider how much it may send; the server's window
  is the model's.
- A reply may run to 262144 tokens, thinking included (`MLX_MAX_TOKENS`): at 58 tokens per
  second or less that is over an hour; `--fix-timeout` and the loop check bound it.
- Memory, measured on the 64 GB Mac with a qwen4-35B-A3B MLX 4-bit: 31 GB with the model loaded and idle. The KV cache takes
  20 KiB per token (only 10 of the 40 layers keep one), 5 GB at 262144 tokens. A 249k-token
  prompt peaked at 46 GB during prefill with `--prefill-step-size 512` (the default here;
  `MLX_PREFILL_STEP`), 50 GB with the server's 2048, and took 317 s (about 800 tokens per
  second). So about 18 GB stays free for the rest of the machine at the worst prompt, about
  33 GB at a short one.
- The server's log: one file per start in `~/.mlx-server/logs/` (`MLX_LOG_DIR`),
  `current.log` links to the newest; old files stay until removed by hand.


Splash (the default; `--backend splash`), once per machine:

```bash
brew install incoai/tap/splash        # 1.9.0 or later (Muse; the scripts pass --reasoning-effort); tested with 1.9.1
hf download AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF \
  Muse-Glimmer-1.5-30B-Uncensored-Q4_K_M.gguf --local-dir ~/models/gguf/muse-glimmer-1.5-30B-unc
hf download meta-models/Muse-Glimmer-1.5-30B-assistant config.json model.safetensors \
  --local-dir ~/models/drafts/Muse-Glimmer-1.5-30B-assistant
# qwen4-35B-A3B, the faster alternative (and the Ollama fallback's files):
hf download SC117/Qwen4-35B-A3B-abliterated-UD-GGUF --include "UD-Q4_K_XL/*.gguf" \
  --local-dir ~/models/gguf/qwen4-35B-A3B-abl-ud
mv ~/models/gguf/qwen4-35B-A3B-abl-ud/UD-Q4_K_XL/*.gguf ~/models/gguf/qwen4-35B-A3B-abl-ud/
D=~/models/drafts/Qwen4-35B-A3B-Dflash2; mkdir -p $D
for f in config.json model.safetensors; do
  curl -fL -o $D/$f https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2/resolve/main/$f
done   # `hf download` of this repo hung on the test Mac
bash ~/.claude/skills/local-code-writer/scripts/splash_server.sh up   # status, down, log
```

The runner starts and stops the server itself, once it has its GPU turn; `splash_server.sh`
(`up`, `down`, `status`, `model`, `name`, `check`, `log`) does it by hand, from anywhere.
- `up` starts `splash serve` with the GGUF and the draft model on port 8001 (`SPLASH_PORT`; ds4
  owns 8000), logs to `~/.splash-server/logs/` and waits until the model is served. Environment:
  `SPLASH_MODEL_DIR` (the GGUF, the first shard of a split one; default
  `~/models/gguf/muse-glimmer-1.5-30B-unc/Muse-Glimmer-1.5-30B-Uncensored-Q4_K_M.gguf`),
  `SPLASH_DRAFT` (default `~/models/drafts/Muse-Glimmer-1.5-30B-assistant` for a Muse Glimmer
  1.5 30B model, `~/models/drafts/Qwen4-35B-A3B-Dflash2` for a qwen4-35B-A3B model, none for
  another), `SPLASH_CTX` (the window, default 393216), `SPLASH_REASONING_EFFORT` (default `max`
  on every request; `request` leaves each request its own; a server already running keeps the
  effort it started with, and `up` says so when it differs) and `SPLASH_MAX_CACHE_DISK`.
- The runner stops the server at exit unless `--keep-server`. A server already answering with
  the model is used and left running; its window must equal `--num-ctx` (default 393216). One
  serving another model stops the run (exit 2). `--model` is the GGUF file; the run talks to
  the server as `openai/local/<name>`.
- Missing model or draft files: the runner exits 2 before the GPU wait and prints the commands
  that fetch them; `splash_server.sh check` does the same alone.
- Thinking is the model's: the runner refuses `--think`. A qwen4 model gets temperature 1.0,
  top_p 0.95, top_k 20, min_p 0; another model on Splash gets Splash's published default for its
  family (no temperature is sent). `--sampling` replaces both.
- Splash's `--idle-release` (default 10 minutes) frees the weights while the server is idle; the
  next request pays a reload of about 20 s. Its SSD KV cache takes up to 32 GiB by default;
  `SPLASH_MAX_CACHE_DISK` caps it.
- Splash refuses a `thinking.key` that is a symbolic link: keep it a plain file or a hard link.
- The Ollama import of the qwen4 GGUF can share the files on disk through hard links (one copy,
  about 36 GB). A fresh `ollama create` writes new blobs, so hard-link again after it.
- Speed and memory, Muse Glimmer 1.5 30B Q4_K_M with its assistant draft, Splash 1.9.1, effort
  max, M5 Pro 64 GB, 2026-12 (tokens per second): prefill 648 at 1.4k tokens, 619 at 15k, 564
  at 64k, 479 at 128k; decode 45 to 60 on code (draft acceptance about 29%); 19 GB resident,
  21 GB at 128k. A Q8_0 build was 1.5x slower to decode and 1.3x slower to prefill at 128k.
- Speed and memory, the qwen4 GGUF on both backends, M5 Pro 64 GB, 2026-12, Splash 1.7.7
  (tokens per second; on 1.9.1 at effort max: prefill 3213 at 1.4k, 2647 at 380k, decode 110 to
  130):

  | Prompt tokens | Prefill Splash / Ollama | Decode Splash / Ollama | Memory Splash / Ollama |
  |---:|---:|---:|---:|
  | 1.4k | 2647 / 1090 | 128.5 / 57.1 | 26 GB / n/a |
  | 64k | 2360 / 961 | 103.8 / 52.0 | 26 GB / 34.6 GiB |
  | 250k | 2154 / 818 | 106.4 / 42.6 | 30 GB / 38.1 GiB |

  The draft accepted 28 to 36% of its proposals. On three benchmark tasks, two rounds, it broke
  3 of 6 runs where Muse broke none (the default bullet in Step 1).

Ollama (the fallback for qwen4, and the home of inkling):

- `OLLAMA_NUM_PARALLEL=1` in Ollama's server environment (the KV cache multiplies by it);
  Ollama.app reads it only at start.
- For inkling, a variant that pins the window, sharing the base weights (the default qwen4
  model pins 262144 in its own Modelfile):

  ```bash
  bash ~/.claude/skills/local-code-writer/scripts/make_ctx_variant.sh inkling-2-mini 262144 \
    inkling-2-mini-256k
  ```

  The runner's `--num-ctx` is the variant's window (262144). The script fails when the chat
  format (`RENDERER`, `PARSER`, `TEMPLATE`) changed. A window that changes between requests
  makes Ollama reload the model, and Ollama cuts the start of an over-long prompt without an
  error.
- inkling's sampling goes through the runner: `--sampling "temperature=1 top_p=1 top_k=0 min_p=0
  repeat_penalty=1"` (the model card's values); a qwen4 model gets its card's values without it. A Modelfile temperature never applies: aider
  sends temperature 0 with every request, and the request wins. Greedy, inkling looped on 3
  tasks out of 3.
- The runner checks the variant with `ollama show` before it waits for the GPU: a missing one
  stops the run at once (exit 2).

ds4 (the alternative), github.com/antirez/ds4 serving `Qwen3.8-Flash-Next-Q2.gguf`. It needs
64 GB of RAM and about 140 GB on a local SSD: the weights are larger than RAM and stream from
the disk. In its checkout:

```bash
make                                   # build
./download_model.sh qwen38-q2          # 137 GiB, once; rerun to resume
```

The runner starts and stops the server itself (`--ds4-dir`, Step 5). By hand, from anywhere:

```bash
S=~/.claude/skills/local-code-writer/scripts
bash $S/ds4_server.sh up --dir <ds4 checkout>   # or DS4_DIR=<ds4 checkout>
bash $S/ds4_server.sh status
bash $S/ds4_server.sh down                      # it holds about 48 GiB until stopped
```

`up` starts `ds4-server` with `--ctx 131072` on port 8000, waits until `/v1/models` answers
(under a minute) and prints the memory plan. It leaves a server already answering as it is,
and refuses when an Ollama model of 2 GB or more is loaded or another process holds the port.
The runner never meets that refusal in normal use: it waits for such a model to unload first.

- The window is the server's `--ctx`, fixed when it starts. The runner's `--num-ctx` must be
  the same number; the runner checks it against the `context_length` the server reports.
- Thinking is chosen by the model alias: `qwen3.8-flash-next-reasoner` has it on. The runner
  refuses `--think` with this backend (`--backend openai`).
- Without `--sampling`, the runner sends Qwen's sampling for thinking mode: temperature 0.6,
  top_p 0.95, top_k 20, min_p 0. aider alone sends temperature 0, and greedy thinking looped:
  one 224-line block 34 times in 68 minutes, no edit.

A prompt longer than the window: ds4 refuses it before any work, Ollama cuts its start with no
error, and aider exits 0 either way. A reply that runs out of room stops with no error, and
aider applies none of its edits. The runner reports both as findings. Keep the brief and the `--read` files well under
the window: the reasoner's thinking needs room.

A run takes the GPU (about 20 GB with inkling, 19 to 21 GB with Muse and 25 to 33 GB with qwen4 on Splash, 35 to 38 GB on Ollama, 48 GB with ds4), often
for 10 to 45 minutes. No two of a Splash server, an mlx_vlm server, a ds4 server and a loaded Ollama model fit
together. The runner takes its turn on the GPU by itself (`scripts/gpu_turn.sh`), with no one
to ask. It queues behind the other runs of both skills, then waits while a ds4, mlx_vlm or Splash
server starts, loads its model or answers another client. A splash, mlx or ds4 run also waits while
Ollama holds a model of 2 GB or more; Ollama unloads such a model after its keep-alive (5
minutes by default). A run stops an idle server of another backend, which never unloads by
itself: an mlx run an idle ds4 or Splash server, a ds4 run an idle mlx_vlm or Splash server, a Splash run an idle ds4 or mlx_vlm server, an Ollama run any of them. The
run starts the moment the GPU is free. While it waits, its stage reads
`waiting for the GPU: <reason>`; `bash scripts/gpu_turn.sh status` shows the queue and what
holds the GPU. A model Ollama keeps with no expiry (`ollama ps` says `Forever`) keeps the run
waiting: tell the user. The checks that need no GPU (arguments, `--test-dir`, the commands) run
before the wait, so a wrong argument stops the run at once. A server on another machine
(`OPENAI_API_BASE` not on `127.0.0.1` or `localhost`) uses its own GPU: the run takes no turn.

## Step 2: Check that the RED tests cover the whole plan

The skill starts only when every idea, hypothesis and assertion of the plan has at least one
test that fails today for the right reason: the missing code, not a syntax error or a wrong
import. Whoever wrote the tests (another skill, Claude or the user), check this yourself.

1. Write a coverage map: one line per item of the plan, with the test or tests that cover it.

   ```
   - "a name longer than 64 characters is refused" -> `a 65-character name is refused`
   - "the retry delay doubles after each refusal" -> `delays are 100, 200 and 400 ms`
   - "a closed log refuses appends" -> MISSING
   ```

2. An item marked MISSING stops the skill. Name the missing tests and ask the user who writes
   them: a local test-writing skill, Claude, or the user. Start again from this step when they
   exist.
3. Run the RED tests. Each one must fail on the missing code. A test that passes already, or
   fails on a syntax error or a wrong import, goes back to whoever wrote it.
4. Grep the existing tests for each signature, field or behaviour the task changes. For a
   behaviour, write down the input that triggers it and grep for that input, not only for the
   changed names and messages. Example: the task makes `open(id)` on an item already open do
   nothing; grep for tests that open the same item twice, not only for `open` or its new
   message. An old test that the task will break goes to the user now, with the change it
   needs; the model may not touch it.

Line and branch coverage cannot be measured before the code exists; Step 7 measures it.

## Step 3: Check that a local run is worth it

The local path has a fixed cost for Claude: the per-file plan, the briefs and the review. On a
small task that cost is larger than writing the code. Measured: a task of about 40 source lines
cost Claude about 67k tokens through local runs, against an estimated 25 to 30k to write it
directly.

Estimate the source lines and files the task adds or changes. When it is about 60 source lines
or fewer, write to the user, in these words: "It is better that Claude writes this task." Give
the estimate: the source lines and files, and Claude's tokens for each path. Then wait for the
user's choice. Over the threshold, give the same estimate and go on.

The threshold rests on one measured small task. A larger one, about 260 source lines in 4
groups, took about 34 minutes of GPU against 4 briefs of 3 to 6 KB and 4 reviews. Step 9
records the same numbers for each task, so the threshold can be checked against them.

## Step 4: Split the task into groups

Split the task's source files into groups of one or two files each, in dependency order: a file
comes after the files it imports. Each group is one run, with its own brief and the RED tests
that its files make green. Small runs with a check after each gave the best measured results;
one large run spent the tokens the skill is meant to save.

Example: a task adds `src/types.ts`, `src/store.ts` (imports types), `src/api.ts` (imports
store) and `src/cli.ts` (imports api). Groups: 1 `src/types.ts` and `src/store.ts`; 2
`src/api.ts`; 3 `src/cli.ts`.

## Step 5: For each group, in order

Each group goes through the same four steps: write its brief, wait for the GPU (the runner
does it), run the reasoner once, check the run. The next group's brief starts only when this
group's tests, type check and lint are green, because the next group reads the files this one
wrote. One type error
may stay: a group that changes a signature breaks its caller until a later group writes that
caller. Name that error in the brief's facts (file and message), and accept that one error
only; any other one stops the next brief.

Example: with the groups of Step 4, group 2 adds a required parameter to a function of
`src/api.ts`; `src/cli.ts` calls it and is written by group 3, so it fails the type check on
the missing argument until group 3 runs. Group 2 is green with that one error.

### 5.1 Write the brief

Copy `assets/brief-template.md` and fill every placeholder; its closing comment says how, and
the comment goes before the run:
- `{{TASK_NAME}}`, `{{GROUP}}`: the task's name and "group <n> of <total>: <files>";
- `{{WRITE_FILES}}`: the group's source files, in backticks. The runner stops before the run
  when this line differs from `--write`;
- `{{PLAN_FILE}}`, `{{PLAN_SECTION}}`: the plan and the task's section;
- `{{TEST_FILES}}`: the RED test files this group turns green;
- `{{PER_FILE}}`: for each source file, the signatures, the exact messages, and the steps of
  each function as a numbered list in words: which call, in which order, which refusal on which
  condition. Code blocks hold only signatures, types and message strings, never a function
  body. With signatures, messages and steps the reasoner wrote correct code; with a loose plan
  it reached green tests with code Claude then rewrote; with the bodies the run copied them, so
  Claude paid for the code twice and the run measured nothing. Before the run, cut any code
  block that reads like the finished function down to its steps;
- `{{FACTS}}`: only what the plan, the tests and the `--read` files do not say;
- `{{LANGUAGE_RULES}}`: the project's style or language rules for this code, or nothing;
- `{{STYLE_FILE}}`: one source file in the house style.

When `{{PER_FILE}}` adds or moves a check (a guard, a refusal, an early return), name the check
right before it and the one right after it, and confirm that order against the existing tests
of that code. The model writes the order the brief gives, a wrong one too. Example: a new "same
item" check placed before an existing "busy" refusal answers a busy caller with success, and the
old tests of the busy case fail.

Pass with `--read`: the plan section, the group's test files, the sources the code imports, the
files earlier groups wrote and the style file. Never pass a test file with `--write`: the
runner refuses it (exit 2), so the model cannot change a test to make it pass. It refuses a
test helper, mock, fixture or test config too (a path under `test/`, `tests/`, `__mocks__/`,
`fixtures/` and the like, or a file such as `vitest.config.ts`): when the plan changes one,
change it yourself before the run. The same holds for test support whose types follow the code
the group changes (a fake built from an interface the group extends): update it before the
run, or the group's tests fail on the fake.

### 5.2 Wait for the GPU

No go to ask: start the run of 5.3 as soon as the brief is ready. The runner waits for its turn
on the GPU and starts the model by itself (Step 1). Tell the user the backend (Splash, mlx, Ollama or ds4),
the model, the window and the group. A run that waits shows the reason in its stage; it is no
failure, so leave it waiting.

### 5.3 Run the reasoner once

```bash
# Muse Glimmer 1.5 30B on Splash (the default: backend, model, window, thinking, sampling and
# edit format need no flag)
bash ~/.claude/skills/local-code-writer/scripts/run_green.sh \
  --brief <brief.md> --write <source file> [--write ...] --read <path> [--read ...] \
  --fix-cmd '<formatter and lint --fix on the source files>' \
  --test-cmd '<command that runs this group's tests>' --test-dir <dir>
# qwen4 on Splash (faster, broke more runs): --model
#      ~/models/gguf/qwen4-35B-A3B-abl-ud/Qwen4-35B-A3B-abliterated-UD-Q4_K_XL-00001-of-00002.gguf
# qwen4 on Ollama (the fallback): --backend ollama --model qwen4-35b-a3b-abl-ud:q4_k_xl
# inkling: --backend ollama --model inkling-2-mini-256k --num-ctx 262144
#      --sampling 'temperature=1 top_p=1 top_k=0 min_p=0 repeat_penalty=1'
# ds4: --backend openai --ds4-dir <ds4 checkout> --model qwen3.8-flash-next-reasoner
#      --num-ctx 131072, with no --sampling
# an MLX model: --backend mlx --model <folder> (window 262144, thinking at the server)
```

- `--test-cmd` is required: it runs after the model, and while it fails the report says
  "tests still failing". It runs the group's RED tests and every existing test file of the
  modules the group edits, so an old test that the change breaks fails in this run, not after
  the last group. `--test-dir` is the folder the commands run in (their working directory),
  relative to the repo root.
- The `--read` files must be inside the repo. Keep the brief outside it (for example in
  `~/.local/state/local-code-writer/`), so the run leaves no new file in the project.
- Run it in the background. Its first lines name `OUT`, the run's folder; take it from the
  `out:` line.
- aider's own test loop stays off by default (`--no-auto-test`): each retry is another
  reasoner turn. `--iterate N` (1 to 10) turns it on: aider runs `--test-cmd` after each reply
  that edits and sends a failure back, at most N more replies, so the model fixes its own code on
  the GPU instead of Claude in review. Give it a `--test-cmd` that writes nothing in the repo
  (coverage off), and that runs only tests the `--write` files can turn green: a test that
  needs another group's code, or that the plan's change breaks (a RED gap, settled in Step 2),
  sends the fix reply into thinking that never ends. Example: a group's first reply was right,
  but 2 tests counted stops the new code no longer sends; the fix reply, with the tests
  read-only, thought about them for 37 minutes. `--fix-timeout S` (default 600, 0 off) stops
  a fix reply past S seconds, with the finding "fix reply over S s": the files keep the replies
  before, and the report is written. Trial, not measured yet (owner 2026-11-30): compare
  Claude's whole-task cost with and without it.
- A run always goes to its end: never stop, kill or restart it. The runner stops one itself
  when the reply loops (the same block of 50 lines or more three times in a row, each copy
  right after the one before), with the finding "thinking loop". The same code drafted,
  drafted again and then answered is the normal shape of a thinking reply, and is no loop.
  Never edit the repo while it runs: the watcher cannot tell your edit from
  the model's, and fails the run.

Exit codes: 0 the report is written (read its Findings); 2 the run did not start (the message
says why); 3 the model or `--fix-cmd` edited outside `--write`, the repo is back as it was and
`report.md` says FAILED; any other code is a bug of the runner, and `report.md` says RUNNER
ERROR with the line.

### 5.4 Check the run

1. Read `<OUT>/report.md`. Read `run.log` and `chat.md` raw, with the Read tool, never through
   a shell filter that shortens output: an edit block cut short looks complete there.
2. When a finding says edit blocks are missing (aider applied none, or a retry sent none),
   recover the complete blocks from the log, from the repo root:

   ```bash
   python3 ~/.claude/skills/local-code-writer/scripts/apply_blocks.py <OUT>/run.log <each --write file>
   ```

   It reports each block as applied, already in the file, or not found.
3. A "thinking loop" finding: the runner stopped the model, often before its answer. A loop
   often starts after the thinking has drafted the files. When `run.log` holds a complete
   draft of a file whose block is missing or cut, you may take that draft: write it to the
   file, check it as in item 4, and say "taken from the thinking" in the run report. With no
   complete draft, go to Step 6; a retry of the same brief samples another path.
4. Run the group's tests, the type checker and the linter on its files.
5. Green: review the diff (`<OUT>/code.diff`; the model's version of each file is in
   `<OUT>/model/`), fix what the review finds, then move to the next group.
6. Not green: go to Step 6.

## Step 6: After a failed run, recommend and wait

First, when the failure comes from the plan or the brief (a wrong fact, a missing signature),
fix that. It is a precondition of any next step, and it does not decide between the two
options: a fixed brief may well give a good local run.

Then only the size of the fix decides. Estimate:
- the fix: the failing tests and their cause, the files and the lines to change;
- the local retry: a narrow brief (only the failing tests and the files to change) and its run
  time. Time = expected received tokens / the model's speed: about 45 per second for Muse
  and 100 for qwen4 on Splash, 50 on Ollama, 40 for inkling, 18 for ds4 (a report's tokens and time give it). Received tokens are about 10
  times the tokens of the code, since most of them are thinking. Example: 50 lines of code are
  about 500 tokens, so about 5,000 received tokens, about 2 minutes with inkling and 5 with
  ds4;
- Claude's own cost to finish: the tokens to read the code, change it and run the checks.

Recommend:
- a local retry when the fix is small: 1 or 2 files, about 50 changed lines or fewer, a retry
  of 10 minutes or less. Example: 2 tests red on one edge case in one file, a retry of about 5
  minutes;
- finishing with Claude when the fix is larger. Example: wrong logic across 4 files, or a retry
  of 40 minutes.

Show the user both estimates and the recommendation, then wait for the user's choice. A retry
follows Step 5 like a first run; after it fails, evaluate again. When Claude
finishes a group, the next group can still go to the local model.

## Step 7: Green means

After the last group:
- every test of the task passes, the RED ones and the ones that existed before;
- the type checker and the linter pass on the changed files;
- line and branch coverage is 100% on the lines the runs added or changed, and the project's
  own coverage gate passes when it has one. Run the project's test command with its coverage
  option and read the changed lines in the coverage report.

Two cases are gaps of the RED step, not failures of the model. They do not go to Step 6:
- Coverage short with every test green. A line that no test asks for: remove it. A test missing
  from RED: name it, and the user chooses who writes it, as for a MISSING item in Step 2. A
  coverage-ignore comment the model added (`/* istanbul ignore */`, `@codeCoverageIgnore`) is a
  finding: remove it.
- An old test fails because the task changes the behaviour it checks, and the grep of Step 2
  did not find it. Change that test in review, as the plan's behaviour requires, and record it
  as a RED gap.

A review can change the design after the last group: the user takes a decision the plan did not
have. Example: the review finds that a stuck request locks a user out, and the user moves a
limit from per user to per session. Then, in this order:
1. Amend the plan with the decision.
2. Send the new tests through the RED step, as for a MISSING item in Step 2: the user chooses
   who writes them.
3. Size the code change as in Step 6, and recommend a local run (Step 5) or
   Claude by that size. Wait for the user's choice.
4. Check Step 7 again on the whole task.

## Step 8: Report each run

The run report, in this form:

```
Status: <GREEN | GREEN AFTER FIXES | NOT GREEN>
## Local code run: <task>, group <n> of <total>
Follow: lmw-log | log: <OUT>/run.log
Model <name> on <Splash | Ollama | mlx_vlm | ds4>, <seconds> s, tokens <sent> sent / <received> received
Files: <each --write file, with lines added and removed>
Runner findings: <none, or each line of report.md's Findings, with how you fixed it>
Tests: <passing>/<total> of this group; type check <ok | errors>; lint <ok | errors>
Fixed in review: <one line per fix: file, what was wrong, the fix>
RED gaps: <none, or each gap and what was done>
Next: <the next group, or the Step 6 recommendation and its estimates>
```

The numbers come from `report.md` and the commands you ran, not from estimates.

A failed run (exit 3), in this form instead:

```
Status: FAIL (edit outside the allowed files)
## Local code run: <task>, group <n> of <total>
Follow: lmw-log | log: <OUT>/run.log
By: <the model | --fix-cmd>, after <seconds> s; paths: <each path report.md lists>
What it changed: <one line per path, from OUT/violations/>
Repo: back as it was before the run
```

## Step 9: Record the run

Append a dated entry to `references/findings.local.md` (create it when missing): the run
report's numbers, the brief's size, the group's files, and what the fixes had in common. When
the run teaches something that is not yet a rule in this file or the brief template, add one
line to `references/lessons.md` too, ending with the entry's date ("(findings <date>)"). The
lesson line stays generic: names from the project belong in the run log only.

After the last group, add one entry for the task: its source lines and groups, the GPU time of
all its runs, the size of each brief, the number of reviews, and Claude's tokens for the task
when the session shows them. Step 3 checks its threshold against these entries.

## Shared files

This skill keeps its own copy of the helper scripts it shares with its test-writing twin, so it
works alone. After a change to one of them, run `bash scripts/sync_shared.sh`; `README.md`
says what it prints.
