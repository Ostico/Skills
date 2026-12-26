---
name: local-test-writer
description: "Hand the failing tests of a planned task to a local model (Muse Glimmer 1.5 30B on Splash by default, or qwen4-35B-A3B on Splash or Ollama, or mlx_vlm, or an OpenAI-compatible local server such as ds4, driven by aider or pi): run the model inside a guard that undoes any edit outside the test files and flags placeholder tests, then review the result before any code is written. Use at the RED step of a planned task, when asked to let a local or free model write tests, to offload test writing from Claude to Splash, Ollama, mlx_vlm or ds4, or to measure whether a local model can be trusted with tests. Not for writing production code with a local model, and not for running the project's existing suite."
---

# Local test writer

A local model writes the RED step of a task: the failing tests, nothing else. Complexity is not
a reason to write them yourself: measured local models write async ordering tests that need
only small fixes (see `references/lessons.md`).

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
  tail -f ~/.local/state/local-test-writer/current/run.log
```

When `command -v lmw-log` finds nothing, add the line that installs it (Step 2). With splash,
mlx or ds4, add the server's log too: the runner prints its path on the `Splash log:`, `mlx log:`
or `ds4 log:` line, or `bash ~/.claude/skills/local-test-writer/scripts/mlx_server.sh log`
(`splash_server.sh log`, `ds4_server.sh log`) finds it, whichever skill started the server. The
speed lines are only there (Splash: one `Done` line per request, with TTFT and tokens per second).

## Step 1: Decide who writes the tests

The local model writes the RED tests of the task; write them directly only when the user says
so. List the tests the plan names for this task and the files they go to: those files are the
run's `--write` files. Split a task into runs of one or two test files each (Step 3: one brief
per run): a brief over more files got the first file's edits and stopped, or no edit at all. A
list of edits to existing tests gets one file per run, or you make the edits by hand before
the run: spread over several files, the model made the first file's edits and stopped.

## Step 2: Prerequisites (once per machine)

Six setups, on Splash, Ollama and ds4, and any MLX model on mlx_vlm; say which one a run uses.
With no `--backend`, the runner picks splash when `--model` is not given or names a `.gguf`
file, and ollama when it names a model:
- **Muse Glimmer 1.5 30B on Splash** (the default: backend, model, window, thinking, sampling
  and edit format need no flag): AtomicChat's uncensored Q4_K_M GGUF (16.9 GB, one file), a
  dense 30B model, served by Splash 1.9.0 or later (`splash serve`; 1.7.7 cannot load it) with
  speculative decoding through Meta's BF16 assistant draft model (5.5 GB; the `dflash-*.gguf`
  drafters are not supported): the replies are the target model's, only faster. The target
  accepted about 29% of the draft's proposals on code. The server forces reasoning effort max on
  every request (`SPLASH_REASONING_EFFORT` gives another); the runner sends num_ctx 393216 (the
  server's window), no sampling (Splash applies the family's published 1.0 / 0.95 / 64, the
  model card's) and aider's whole edit format (below). Thinking is the model's, so the runner
  refuses `--think`. Measured on the 64 GB Mac (M5 Pro), Splash 1.9.1: prefill 650 tokens per
  second at 1.4k tokens, 480 at 128k; decode 45 to 60 on code; 19 GB resident, 21 GB at 128k;
  about 90 s to start. On three benchmark tasks (one RED, two GREEN), two rounds each, it wrote
  54% of qwen4's output tokens but took 1.55x as long, and none of its 6 runs broke: identical
  scores in both rounds, no tsc or eslint error.
- **qwen4-35B-A3B on Splash** (the faster alternative: `--model
  ~/models/gguf/qwen4-35B-A3B-abl-ud/Qwen4-35B-A3B-abliterated-UD-Q4_K_XL-00001-of-00002.gguf`):
  an abliterated build of Unsloth's dynamic UD-Q4_K_XL GGUF (34 GB, two shards),
  mixture-of-experts with 3B active parameters, with a DFlash2 draft model trained on the
  original qwen4 (the target accepted 28 to 36% of its proposals). The runner sends temperature
  1.0, top_p 0.95, top_k 20, min_p 0 and the whole edit format. Decode 110 to 130 tokens per
  second, 25 GB resident, about 10 s to start. On the same tasks and rounds it broke 3 of 6
  runs: tests that failed against the reference (api 0 of 21), logic that timed out, and once a
  reply that left out the fence closing the first file, so aider wrote both files into it and
  left the second one empty. Counting a rerun for each broken run, Muse reached a good result
  in about 20% less time.
- **qwen4-35B-A3B on Ollama** (the fallback: `--backend ollama --model
  qwen4-35b-a3b-abl-ud:q4_k_xl`): the same GGUF, at about half the speed of Splash and 8 GB more
  memory. The runner sends `--think true`, num_ctx 262144 (its Modelfile pins the same), the same
  sampling and aider's whole edit format. Measured on the 64 GB Mac, one request per prompt
  size: prefill about 820 to 1090 tokens per second; generation 57 tokens per second at a
  1.4k-token prompt, 52 at 64k, 42.6 at 250k; 34.6 GB resident at 64k, 38 GB at 250k. An MLX
  4-bit build of the same model on mlx_vlm fell to 35.7 and 15.5 tokens per second and peaked at
  47 GB, so MLX is not the default.
- Edit format: asked for SEARCH/REPLACE blocks (`--edit-format diff`), qwen4 wrote new files
  whole ("Both files are new, so I will write them whole") and aider applied nothing. The runner
  gives aider's whole edit format to every model whose name holds `qwen4` or `muse-glimmer`
  (Muse was measured with it only), and diff to the others; `--edit-format` overrides it.
- **inkling-2-mini on Ollama** (the alternative): MLX, 20 GB; mixture-of-experts, 26.4B
  parameters, its middle layers run three times per token. It reasons inside those loops, so
  its reasoning cannot be turned off; it runs with thinking at its default level (no
  `--think`). Window 262144, through the variant below. On a hard two-file benchmark task its
  tests caught 41, 39 and 21 of 42 mutants in three runs (mean 67%); the 21 run wrote one file
  and left the other empty, so check every `--write` file (Step 5).
- **ds4 with `qwen3.8-flash-next-nothink`** (the fast fallback): `Qwen3.8-Flash-Next-Q2.gguf`
  served by `ds4-server` (github.com/antirez/ds4), thinking off through that alias. About 2.5
  times faster than the 27B on Ollama, with tests as good or better (`lessons.md`). On the same
  benchmark task: 36 of 42 mutants, then 0 (a broken file); mean 43%. It needs 64 GB of RAM
  and about 140 GB on a local SSD: the weights are larger than RAM and stream from the disk.
- **A dense coding model of about 27B on Ollama** (the last resort): `qwen3.8:27b-q8_0`
  (30 GB, no streaming), thinking off.

The mixture-of-experts `qwen3.6:35b-a3b` (3B active parameters) failed on async and
child-process tests; Flash-Next, also mixture-of-experts, did not. Judge a model by its measured runs
(`lessons.md`), not by its architecture.

For all:
- aider on Python 3.12 (3.13 crashes on `audioop`):
  `uv tool install --force --python 3.12 aider-chat`.
- The `lmw-log` command, to follow a run (one command for this skill and `local-code-writer`):
  `bash ~/.claude/skills/local-test-writer/scripts/install_lmw_log.sh` (it links
  `~/.local/bin/lmw-log` to this skill's `scripts/follow_run.sh`).
- Only for `--agent pi` (Step 4): pi on the `PATH`,
  `npm install -g --ignore-scripts @earendil-works/pi-coding-agent` (measured with 1.5.0).

mlx_vlm (only for `--backend mlx`, which has no default model: pass `--model <folder>` or set
`MLX_MODEL`): `pip install mlx-vlm` (measured with 0.8.3) gives `mlx_vlm.server`; the model
folder holds `config.json` and the safetensors. The runner starts and stops the server itself,
once it has its GPU turn; by hand, from anywhere:

```bash
bash scripts/mlx_server.sh up --model <folder>   # or MLX_MODEL=<folder>
bash scripts/mlx_server.sh status
bash scripts/mlx_server.sh down     # it holds about the weights' size until stopped
```

`up` starts `mlx_vlm.server --model <folder> --host 127.0.0.1 --port 8080 --max-tokens 262144
--enable-thinking --prefill-step-size 512` (port: `MLX_PORT`), logs to
`~/.mlx-server/logs/` and waits until `/health` says the model is loaded. It refuses while a ds4-server runs, while
Ollama holds a model of 2 GB or more (unless `--stop-ollama`), or while the port holds a server
with another model.
- The server names a model by the folder it was started with, as an absolute path; the runner
  sends that path as the model name. A request naming any other model makes the server unload
  its own and look for the name on the Hugging Face Hub, so the runner checks `/health` first.
- Thinking is on at the server, for every request: the runner refuses `--think`. The reply
  arrives as `reasoning_content` then `content`; `lmw-log` shows both.
- The runner sends temperature 1.0, top_p 0.95, top_k 20 and min_p 0 (the model's
  generation_config); `--sampling` replaces them.
- The server's window is the model's (it reports 1048576); `--num-ctx` defaults to 262144 and
  only tells aider how much it may send.
- A reply may run to 262144 tokens, thinking included (`MLX_MAX_TOKENS`): at 58 tokens per
  second or less that is over an hour. A looping reply is stopped by the runner's loop check.
- Memory, measured on the 64 GB Mac with a qwen4-35B-A3B MLX 4-bit: 31 GB with the model loaded and idle. The KV cache takes
  20 KiB per token (only 10 of the 40 layers keep one), 5 GB at 262144 tokens. A 249k-token
  prompt peaked at 46 GB during prefill with `--prefill-step-size 512` (the default here;
  `MLX_PREFILL_STEP`), 50 GB with the server's 2048, and took 317 s (about 800 tokens per
  second). So about 18 GB stays free for the rest of the machine at the worst prompt, about
  33 GB at a short one.
- The server's log: one file per start in `~/.mlx-server/logs/` (`MLX_LOG_DIR`),
  `current.log` links to the newest; old files stay until removed by hand.

ds4 (in its checkout):

```bash
make                                   # build
./download_model.sh qwen38-q2          # 137 GiB, once; rerun to resume
```

The runner starts and stops the server itself (`--ds4-dir`, below); by hand, from anywhere:

```bash
bash scripts/ds4_server.sh up --dir <ds4 checkout>   # or DS4_DIR=<ds4 checkout>
bash scripts/ds4_server.sh status
bash scripts/ds4_server.sh down                      # it holds about 48 GiB until stopped
```

`up` starts `ds4-server -m gguf/Qwen3.8-Flash-Next-Q2.gguf --ssd-streaming --ctx 131072
--prefill-chunk 1024 --port 8000`, logs to `~/.local/state/local-test-writer/ds4-server.log`,
waits until `/v1/models` answers (under a minute) and prints the memory plan (47.6 GiB). It
leaves a server already answering as it is, and refuses when an Ollama model of 2 GB or more is
loaded (unless `--stop-ollama`; a small embedding model fits beside it) or another process
holds the port. The runner never meets that refusal in normal use: it waits for such a model to
unload first.

- `/v1/models` lists `qwen3.8-flash-next`, `-chat` and `-reasoner`, not `-nothink`: the server
  still resolves the `-nothink` alias.
- The window is the server's `--ctx`, fixed when it starts; the runner's `--num-ctx` must be
  the same number (the runner checks it against the `context_length` the server reports).
  `scripts/ctx_budget.py` and `make_ctx_variant.sh` are for Ollama only.
- Thinking is chosen by the model alias, not by a parameter: `qwen3.8-flash-next-nothink` off
  (the default), `qwen3.8-flash-next-reasoner` on. The runner refuses `--think` with this
  backend.
- A prompt longer than `--ctx` is refused (HTTP 400 `context_length_exceeded`, before any
  prefill); aider still exits 0 and writes nothing, so the runner reports it as a finding.
- A reply that runs out of room in `--ctx` stops with `finish_reason: "length"`, with no error;
  aider then applies none of its edits ("has hit a token limit!"), and the runner reports that
  too. Leave the reply room: brief and `--read` files well under the window.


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
bash scripts/splash_server.sh up      # status, down, log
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
  3 of 6 runs where Muse broke none (the default bullet in Step 2).

Ollama (the fallback for qwen4, and the home of the other models):
- `OLLAMA_NUM_PARALLEL=1` in Ollama's server environment (the KV cache multiplies by it);
  Ollama.app reads it only at start.
- The qwen4 model, once (Ollama 0.40.21 or later knows qwen4). Its GGUF comes in two shards,
  which `ollama pull hf.co/...` refuses, so download the folder and import it. After the Splash
  recipe the shards are already in `~/models/gguf/qwen4-35B-A3B-abl-ud`: skip the download and
  run the rest from there:

  ```bash
  hf download SC117/Qwen4-35B-A3B-abliterated-UD-GGUF --include "UD-Q4_K_XL/*.gguf" \
    --local-dir ~/models/gguf/qwen4-35B-A3B-abl-ud
  cd ~/models/gguf/qwen4-35B-A3B-abl-ud/UD-Q4_K_XL
  printf 'FROM .\nRENDERER qwen4\nPARSER qwen4\nPARAMETER temperature 1\nPARAMETER top_k 20\nPARAMETER top_p 0.95\nPARAMETER min_p 0\nPARAMETER num_ctx 262144\n' > Modelfile
  ollama create qwen4-35b-a3b-abl-ud:q4_k_xl -f Modelfile   # then the .gguf files can go
  ```

  Ollama loads it with the whole 262144-token KV cache, so its memory barely grows with the
  prompt. It maps the weights from the file: `footprint` misses them, the process's resident
  size counts them.
- A variant that pins the window. Sampling values in it apply outside aider only: in a run,
  `--sampling` carries them (below).
  A Qwen model runs with thinking off: it ran 3 to 5 times faster with no better tests.
  inkling's thinking cannot be turned off.

  ```bash
  python3 scripts/ctx_budget.py <model>       # largest window that fits now
  bash scripts/make_ctx_variant.sh qwen3.8:27b-q8_0 122880 qwen3.8-27b-nothink-120k \
    temperature=0.7 top_p=0.8 top_k=20 min_p=0 presence_penalty=1.5 repeat_penalty=1
  ```

  For inkling-2-mini: `bash scripts/make_ctx_variant.sh inkling-2-mini 262144
  inkling-2-mini-256k`, and its sampling through the runner: `--sampling "temperature=1 top_p=1
  top_k=0 min_p=0 repeat_penalty=1"` (its generation_config sets temperature 1.0; Unsloth's guide
  adds no truncation). A Modelfile temperature never applies: aider sends temperature 0 with
  every request, and the request wins. Greedy, inkling looped on 3 tasks out of 3. Its reasoning streams into
  the run log (`lmw-log` shows it live). At `--think none` it still reasoned, but streamed
  nothing until the end, so aider cut it at litellm's 600 s; the runner now gives aider an API
  timeout as long as `--timeout`.

  The variant shares the base weights; the script fails if the chat format (`RENDERER`,
  `PARSER`, `TEMPLATE`) changed. A window that changes between requests makes Ollama reload
  the model, and Ollama cuts the start of an over-long prompt without an error.
- The runner checks the variant with `ollama show` before it waits for the GPU: a missing one
  stops the run at once (exit 2).

A run takes the GPU and 20 to 48 GB for 5 to 20 minutes. No two of a Splash server, an mlx_vlm server, a ds4
server and a loaded Ollama model fit together, nor do two large Ollama models. The runner takes its turn on the GPU
by itself (`scripts/gpu_turn.sh`), with no one to ask:
- It queues behind the other runs of both skills.
- It waits while a ds4, mlx_vlm or Splash server starts, loads its model or answers another
  client.
- A splash, mlx or ds4 run also waits while Ollama holds a model of 2 GB or more. Ollama unloads such a
  model after its keep-alive (5 minutes by default).
- A run stops an idle server of another backend, which never unloads by itself: an mlx run an
  idle ds4 or Splash server, a ds4 run an idle mlx_vlm or Splash server, a Splash run an idle ds4
  or mlx_vlm server, an Ollama run any of them. Ollama queues its own
  requests and swaps an idle model out. That includes a server kept with `--keep-server`.
- The checks that need no GPU (arguments, `ollama show`, `--test-dir`, the commands) run before
  the wait, so a wrong argument stops the run at once.
- A server on another machine (`OPENAI_API_BASE` not on `127.0.0.1` or `localhost`) uses its own
  GPU: the run takes no turn.

The run starts the moment the GPU is free. While it waits, its stage reads `waiting for the
GPU: <reason>`, and `bash scripts/gpu_turn.sh status` shows the queue and what holds the GPU. A
model Ollama keeps with no expiry (`ollama ps` says `Forever`) keeps the run waiting: tell the
user. When you start a run, tell the user which backend, model and window it loads. With splash or mlx,
once the run has its turn and the server does not answer, it starts it with
`splash_server.sh up` or `mlx_server.sh up` and stops it when the run ends. For ds4,
run the runner with `--backend openai --ds4-dir <ds4 checkout>` (Step 4): once it has its turn
and the server does not answer, it starts it with `ds4_server.sh up` (`--ctx` = `--num-ctx`)
and stops it when the run ends; a server already answering is used and left running.
`--keep-server` keeps a started one for the next run. The speed lines of a run (`prefill chunk
... avg=`, `decoding ... avg=`) are only in the server's log.

## Step 3: Prepare the brief

Read the section of `references/languages.md` for the test files' language: its helpers, brief
rules, review checks and commands add to the steps here. A language without a section: tell the
user, use these steps alone, and treat the run as a measurement (record it, then write the
section).

- Write any test infrastructure the tests need and the project lacks, before the run, in the
  helpers file: anything that talks to a process, a socket, a certificate or a clock. For
  example: a child process that loads the code under test, a cross-process lock, a client that
  trusts the test CA, a request in the protocol each listener speaks (plain HTTP or TLS), a fake
  clock or the code's own clock option set up. The model uses a helper well and writes one badly (a
  child process that never imports the code under test, a leaf certificate trusted as a CA,
  HTTPS sent to a plain-HTTP listener). Commit it, so the guard sees a clean tree.
- Copy `assets/brief-template.md`. It points the model at the plan section instead of copying
  it: pass the section, the sources the tests import, the helpers and one test file for style
  with `--read`. `python3 <this skill>/scripts/testnames.py match <source> [...]`, run in the
  target repo's root, lists the test files named after each source, the files to extend or to
  read for style.
- Its facts list holds only what those files do not say: a missing signature, a value the plan
  leaves open, and one line for each pair of behaviours that read alike saying what separates
  them. Copy nothing the model can read.
- A module the tests import that does not exist yet: pass with `--read` a file of its
  interfaces (its exports and their types, from the plan). Without it the model asked to read
  the missing file and wrote no test.
- Grep every test file for each signature, field or input shape the task changes: the tests
  that use it change too. For a behaviour the task changes, grep for the input that triggers
  it, not only for the changed names and messages. Example: the task makes `open(id)` on an
  item already open do nothing; grep for tests that open the same item twice. Briefs missed
  such tests in four tasks; list each one under "Existing tests that change".
- Give one way to do each thing, never two options: the model mixed both and argued with
  itself in comments.
- Tests that share a setup: name the function that builds it and say the later tests reuse
  it; otherwise each test built its own.
- Name each import a new test needs and each one that stays; never "drop it if unused".
  `review_stats.py` ignores imports: check them with the type checker in review.
- Name the helper for each setup step in the facts ("start the server with `<starter
  helper>`; never build its config by hand"): a general "use the helpers" does not reach them,
  and the model then builds the setup itself with invented fields.
- Name every interface field the tests use, and every constant they need to build an input or
  compute a value, with its module ("import `<CONSTANT>` from `<module>`"): the model guesses a
  missing one. A value the plan gives is asserted as the plan writes it, not through the
  constant: a test that imports the value it checks passes whatever the value is.
- Give every expected value as a number, also one that follows from a rule (for "the delay
  doubles at each refusal", write the delays each test expects, not the rule): from the rule
  alone the model got every derived value wrong, from the numbers every one right.
- When the task changes what an existing test checks, list that test under "Existing tests that
  change" with the change, or "delete". A test that must stay as it is goes in the facts
  ("`<test name>` stays as it is"), not under that heading: the runner reports a test named
  there and left unchanged as "briefed change not made". Without either, the model changes the
  existing assertion itself. The runner and `review_stats.py` read the list.
- For a refusal whose input has several parts, give the accepted case as code in that test's
  own fact line: the base value and the one part changed. Described in words, the model changed
  two parts at once; listed among general facts, the model skipped it.
- One brief per run: a split task gets one brief per run, each naming only that run's `--write`
  files in backticks on its "You may edit ONLY these files:" line. The runner compares that line
  with `--write` and refuses the run (exit 2) when they differ; a file named outside `--write`
  would fail the run at the guard after the whole model run.
- Waits: a test that waits for an event only the new code sends also stops waiting on what the
  old code sends (its answer, its error), then asserts; otherwise it hangs in RED until the
  timeout instead of failing. Name the event that ends the operation (the server's answer, not
  a log file that grows before the operation ends): an assertion after a middle step ran too
  early. The template has both rules; name the events in the facts.
- An existing-test change made the same way in many tests (a rename): one pattern line,
  "- all tests: `<old>` -> `<new>`", under "Existing tests that change". The runner reports a
  test changed only by those replacements as briefed; listed by description, every one was a
  finding.
- An order a helper needs (call it before the server starts) goes in the facts, not only in the
  helper's doc comment: the model does not follow an order it only finds there.
- Every fact in the brief is checked: a mechanism you prescribe, you have run. A wrong fact
  costs a rewrite (a blocking call for a child process that calls back a server running in the
  test's own process: the server never answers).
- Give the unit of each constant the tests compute with: the model has read a milliseconds
  constant divided by 1000 as days.
- Never ask the model to run the type checker or the linter: a RED test makes them fail, and the
  model then "fixes" the source.

## Step 4: Run inside the guard

When this session's context is large, run Steps 4 and 5 in one subagent, so the main session
pays two turns, not ten. Its prompt holds this file's path, the brief path, the command, and the
instruction to return the run report of Step 5 and nothing else. Show that report to the user as
it is.

```bash
# Muse Glimmer 1.5 30B on Splash (the default: backend, model, window, thinking, sampling and
# edit format need no flag)
bash scripts/run_aider_tests.sh --brief <brief.md> \
  --write <test file> [--write ...] --read <path> [--read ...] \
  --fix-cmd '<formatter and lint --fix on the test files>' \
  --test-cmd '<command that runs only those tests>' --test-dir <dir> [--out <dir>]
# --test-dir: the folder both commands run in (their cwd), not the tests' folder
# qwen4 on Splash (faster, broke more runs): the same with --model
#      ~/models/gguf/qwen4-35B-A3B-abl-ud/Qwen4-35B-A3B-abliterated-UD-Q4_K_XL-00001-of-00002.gguf
# qwen4 on Ollama (the fallback): the same with --backend ollama
#      --model qwen4-35b-a3b-abl-ud:q4_k_xl
# inkling: the same with --backend ollama --model inkling-2-mini-256k --num-ctx 262144
#      --sampling 'temperature=1 top_p=1 top_k=0 min_p=0 repeat_penalty=1'
# ds4: the same with --backend openai --ds4-dir <ds4 checkout>
#      --model qwen3.8-flash-next-nothink --num-ctx 131072, with no --sampling
# 27B: --backend ollama --model qwen3.8-27b-nothink-120k --num-ctx 122880 --think false
# an MLX model: --backend mlx --model <folder> (window 262144, thinking at the server)
```

Build the command from this step and Step 2 each time, never from a past run's command: the
backend may differ. Leave `--out` out unless the user names a folder: the default is a new
folder under `~/.local/state/local-test-writer/runs/`, which survives a reboot and keeps a copy
of the brief. Keep the brief, the plan, every `--read` file and any probe files there or in the
repo's ignored files, not in a temp dir. Take `OUT` from the runner's own `out:` line, never
from the newest folder under `runs/`: that read the previous run's report once.

Lint rules whose errors RED expects and GREEN removes (a rule that fires only because the
function under test still has its old signature, such as `no-confusing-void-expression` while it
returns void): pass them as `--red-lint-ok '<rule>,<rule>'`, so they do not count as errors left
after `--fix-cmd`.

It runs aider once with no commits and no shell commands; runs `--fix-cmd`; undoes every change
outside `--write`; scans the added lines for placeholders and for reasoning left in comments;
runs the test command; writes `report.md`. A `--write` file with uncommitted changes is kept
as it was in `OUT/before/`, and `tests.diff` is measured from it.

`--agent pi [--max-turns 40]` runs pi instead of aider, with the same guard, checks and report. It needs
`--backend splash`, `ollama` or `openai`: the runner refuses it with mlx (pi sends no sampling;
Splash applies its own).

Which agent, by what the run needs:
- aider (the default): the files the model needs are known and given with `--write` and
  `--read`, and the result is edits. One turn, one reply of SEARCH/REPLACE blocks (whole files
  with qwen4 and Muse), no repo map, the fewest tokens. On the measured test runs its tests needed as few review changes as
  pi's or fewer, except one run where it dropped the whole reply (`lessons.md`). Its
  failures: a reply whose edits it drops, a SEARCH block that does not match.
- pi: the model has to find its own context (callers, the tests that cover a function, the
  conventions of nearby files), or aider dropped the reply of this brief before. pi reads,
  greps and lists files in a loop and edits with tool calls, so no edit is lost; it costs more
  turns and reads more tokens, so it needs `--max-turns`. Time is mixed: slower on small runs,
  faster on two large ones. On the measured runs it matched aider on PHP test edits and needed
  more review changes on large multi-file TypeScript ones.
- A run whose output is not edits, such as a code review: pi, not this runner. Run pi directly
  with read-only tools (`--tools read,grep,find,ls`) and the diff or the files in the prompt;
  aider's edit format brings nothing there, and `run_aider_tests.sh --agent pi` gives pi edit
  and write. Not measured yet.
- When a choice is not clear from the above, use aider and record the run.

With `--agent pi`, pi gets the tools read, grep, find, ls, edit and write (no shell), and the brief and the `--write` and
`--read` files attached. `scripts/pi_guard.ts` refuses an edit outside `--write` before it
happens and ends the run at the first tool call after `--max-turns` turns (up to N+1 requests);
`scripts/pi_run.py` writes `run.log` (the reply and one line per tool call), `events.jsonl`,
`pi-stderr.txt` and `pi-summary.txt` (its own errors go to `pi-run.txt`). `--think` is refused
with pi. With Ollama, pi cannot pin the window per request: the runner refuses a model whose
own `num_ctx` is not `--num-ctx` (use a variant from `make_ctx_variant.sh`). The report adds a
finding for the turn limit, for a reply that ended in an error or ran out of room, and for an
edit outside `--write` that pi_guard refused (the same intent fails an aider run), and a Note
for other failed tool calls.

A run always goes to its end. Never stop, kill or restart it, whatever the log shows: no
timeout by default (`--timeout` only when the user asks for one), and no early end because the
reply looks wrong. The runner stops one itself when the reply loops (the same block of 50 lines
or more three times in a row, each copy right after the one before), with the finding "reply
loop": such a reply never ends and gives no edit. Copies with other text between them, such as
a draft and its final version, are no loop.
With a qwen4 model on Splash or Ollama, or `--backend mlx`, the runner sends temperature 1.0, top_p 0.95, top_k 20, min_p 0.
Another model on Splash gets Splash's published default for its family (no temperature is sent).
With a `*reasoner*` alias the runner sends Qwen's thinking sampling (temperature 0.6, top_p
0.95, top_k 20, min_p 0); aider alone sends temperature 0, and a greedy thinking run looped
until the window was full. The `-nothink` alias stays greedy (temperature 0): every measured
test run used it with no loop, and the loop guard covers it. A thinking model on Ollama needs
`--sampling "temperature=T top_p=P ..."` with its card's values (Qwen thinking: `temperature=0.6
top_p=0.95 top_k=20 min_p=0`): without it the run is greedy, whatever its Modelfile says. Everything the runner finds goes under "Findings" in `report.md`, and
expected facts (a `--write` file dirty before the run, one not named like a test file, a SEARCH
block fixed on aider's retry) under "Notes", which `review_stats.py` does not count; it exits 0;
it exits 2 only when no run can start (bad arguments, the model not in Ollama or not served by
the server, missing Splash model or draft files, an mlx_vlm or Splash server that does not start or holds another model). Any other exit code is a bug of the runner: `report.md` says `RUNNER ERROR`
with the line that failed; report that to the user, with no review.

One failure is fatal and fails fast: an edit outside the `--write` files, by the model or by
`--fix-cmd`. A watcher stops aider within seconds, the repo goes back exactly as it was before
the run (the `--write` files too, and a file that already had uncommitted changes goes back to
the copy the runner took at the start, in `OUT/dirty-before/`), `report.md` starts with
`FAILED` and lists the paths, and the runner exits 3. Do not fix, reuse or rerun anything from
a failed run: report it to the user with the failure form below; the next step is the user's
call.

Do not edit the repo while a run is going, not even a file of yours outside the tests (the plan,
a helper): the watcher cannot tell your edit from the model's and fails the run. Note the edit
and make it after the report.

When you start a run or hand it to the subagent, show the follow block of "Start" again. The
runner prints the run's own folder (`out:` and `log:` lines) as it starts; they go in the run
report.

Findings never block the next step: you fix every one of them in Step 5, then report it with
its fix. Never rerun the model on your own; a rerun is the user's call.

## Step 5: Review before the tests count

Read `run.log` and `chat.md` raw (the Read tool, or python writing to a file you then Read),
never through a shell wrapper that compresses tool output (rtk, headroom): it shows a log with
folded or repeated lines that look garbled, and a supervisor rewrote by hand tests that were
whole in `run.log`.

Read `tests.diff` and `test-output.txt`:
- every test the plan names exists, with the plan's values and every assertion the plan lists
  for it (the model has left half of a test's checks out, twice);
- each one fails for the stated reason: a missing module, export or behaviour, not a syntax error,
  a wrong import path or a test that hangs; a test that passes today needs a reason in the
  report (a check that something is absent, a behaviour that already holds);
- each one would fail if the code were wrong: an ordering test that ordering cannot break, a lock
  test that never waits, a child process that never runs the code under test, an assertion
  weaker than the plan, a failure swallowed (the language section lists the usual forms);
- each test of a refusal has its accepted case too (the same call or request with the one
  input changed is accepted): a refusal alone passes on any broken path that refuses too;
- each test changes one input against its accepted case: two wrong inputs at once cannot tell
  which check refused;
- every fact of the brief is used in the test it names;
- the existing tests are untouched and still pass.

Fix small defects yourself (a moved line, a missing await, a regex flag) and note them. A test
that needs rewriting is rewritten by you and counted; if more than one does, say so: the run
failed for this kind of test.

To see why each test fails, not only the first missing import: run the tests with a test
runner config kept outside the repo (in `OUT/`) that maps the missing module to a stub that
throws (the language section names the script or the recipe). Each test must then fail on its
own missing piece.

When a version of the code already exists outside the repo (a scratch or a reference
implementation), run the model's tests against it now, with the same config outside the repo,
before any code goes into the repo. A test that fails there is a wrong fact in the brief or a
model error: fix it before implementing. Checking the mechanisms is not enough: run the exact
steps of each test. There every test passes, so also make each one fail on a mutation of the
line it covers (a mutated copy of the source, outside the repo): a test that still passes
checks nothing.

Fix every runner finding, whatever the model left (none of them fails the run):
- a reply loop: the run wrote no test; report it, and a rerun is the user's call (Step 4);
- aider failed, stopped by `--timeout`, or no test added: write yourself every test the plan
  names that is missing (they count as added in review);
- a `--write` file missing, empty or unchanged after the run: the model wrote the other files
  and stopped. Check every `--write` file for its tests even without this finding (the runner
  reports it only for two or more files). Recommend a rerun on that file alone (a brief naming
  only that file); the rerun is the user's call, and without it you write that file's tests;
- the prompt is longer than the window: the model saw nothing (ds4) or a prompt cut at its start
  (Ollama). Write the tests yourself as above, and say in the report how much to cut (fewer
  `--read` files, a plan section instead of the plan) before the user's next run;
- the reply hit the token limit: no edit was applied, whatever `chat.md` shows. Write the tests
  yourself (the reply in `chat.md` can be a start, but review it as your own), and say in the
  report how much room the next run needs;
- SEARCH blocks without their `>>>>>>> REPLACE`: take each file's text from the reply in
  `run.log` (after `=======`, up to the closing fence) in place of what aider wrote, then review
  it like the others. Seen with a brief that had no facts, so check the brief kept its facts;
- aider applied none of the reply's edit blocks, for any cause (a second turn after it added a
  file the reply named; the runner's `aider_entry.py` declines those, so this is the fallback):
  the runner applied them from `run.log` (`applied-blocks.txt`, `scripts/apply_blocks.py`).
  Review them like the others; write yourself any block it could not apply;
- aider asked again for SEARCH blocks that did not match and the retry turn sent no edit block
  (the model said what it would fix and stopped): the runner applied the reply's blocks from
  `run.log` the same way, leaving the ones aider applied. Seen when the model broke off a block
  ("Wait, I need to append...") and wrote it again in full: the full one is the edit;
- a test you would write yourself whose complete block is in `run.log`: apply it with
  `apply_blocks.py`, not by hand, and in both places, so `review_stats.py` counts it as the
  model's (kept), not as added in review: from the repo root
  `python3 <skill>/scripts/apply_blocks.py <OUT>/run.log <file>`, then the same from `<OUT>/model`
  with `../run.log`. Say so in the report;
- a SEARCH block still did not match after aider's last retry: its edit is missing; write it
  yourself;
- an invisible character written as it is in an added line (`invisible-chars.txt`): write it
  as an escape (`\u3164`), so the reader sees it;
- a test file does not parse: repair it, then review its tests like the others;
- a placeholder: replace it with the real test the plan names;
- reasoning left in comments: delete it, and keep one copy of a test written twice;
- an existing test changed or removed that the brief's "Existing tests that change" does not
  name: put it back as it was. A "briefed change not made": make it. The changes the brief
  named are listed in the report apart; check that each is the one the brief gives;
- a `--write` file had uncommitted changes (a Note, not a finding): check that `tests.diff`
  holds only the model's lines and that the user's lines are still there;
- a `--write` file not named like a test file (a Note): the guard let the model edit it, so read
  its diff as production code; when it is a source file, keep only the changes the brief asked
  for.

Then measure the review against the model's version, which the runner keeps in `OUT/model/`:

```bash
python3 scripts/review_stats.py --run <OUT>     # from the repo root: every file in OUT/model/
# or, file by file:
python3 scripts/review_stats.py --report <OUT>/report.md <OUT>/model/<test file> <test file> [...]
```

Add `--lang <profile>` when the run had one. Both forms write `review.md` next to `report.md`.

It matches tests by name (typographic quotes read as plain ones) and leaves out the tests that
were there before the run and that nobody changed (`OUT/before/`). Each test is kept
(unchanged), fixed (at least half as the model wrote it, or an existing test put back),
rewritten, removed (a new test the review took out), deleted (an existing test the model
deleted and you left deleted: since you put back every deletion the brief did not ask for, it
counts as asked, not as an error), or added in review. It prints the share of the final test
lines the review changed and the run's status, the label your report starts with. It writes
the same output to `<OUT>/review.md`: read that file when the shell compresses command output.
- `DONE WITH WARNING`: serious errors fixed: a test rewritten, removed, or written by you (aider
  failed, timed out or left tests out);
- `DONE WITH NOTICE`: small errors fixed only: small fixes, runner findings fixed;
- `DONE`: nothing to fix;
- `FAIL`: an edit outside the `--write` files (runner exit 3); no review, no status from the
  script.
Use the script's status as it prints it; never pick a milder one.

The run report, in this form (the subagent returns exactly this):

```
Status: <DONE | DONE WITH NOTICE | DONE WITH WARNING> (<the reason review_stats.py prints>)
## Local test run: <task>
Follow: lmw-log | log: <OUT>/run.log
Model <name> on <Splash | Ollama | mlx_vlm | the server>, thinking <off|level, or the alias that sets it>, <seconds> s, tokens <sent> sent / <received> received
Runner findings: <none, or each line of report.md's Findings, each with how you fixed it>
Tests from the model: <N>; kept <K>, fixed <F>, rewritten <R>, removed <D>; added in review <A>
Changed in review: <X>% of the final test lines
Good: <one line per kind of test the model got right>
Wrong: <one line per defect: test name, what was wrong, the fix>
Rewritten: <one line per rewritten or removed test: name, why>
Fail for the right reason: <yes, or the tests that do not>
```

The numbers come from `report.md` and `review_stats.py`, not from estimates.

A failed run (exit 3), in this form instead:

```
Status: FAIL (edit outside the allowed files)
## Local test run: <task>
Follow: lmw-log | log: <OUT>/run.log
By: <the model | --fix-cmd>, after <seconds> s; paths: <each path report.md lists>
What it changed: <one line per path, from OUT/violations/>
Repo: back as it was before the run (git status clean of the run's changes)
```

## Step 6: Record the run

Append a dated entry to `references/findings.local.md` (create it when missing): the run
report's numbers, the brief and test sizes, and what the rewrites had in common. When the run
teaches something that is not yet a rule in this file, the brief template or `languages.md`,
add one line to `references/lessons.md` too, ending with the entry's date
("(findings <date>)"). The lesson line stays generic: names from the project belong in the
run log only.
