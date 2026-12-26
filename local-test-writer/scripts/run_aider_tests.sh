#!/usr/bin/env bash
# Run aider (or pi) with a local model (mlx_vlm, Ollama, or an OpenAI-compatible local server such as ds4)
# to write tests, inside a guard that undoes anything it touched outside the files it was given.
#
# Usage:
#   run_aider_tests.sh --brief FILE [--model NAME] [--num-ctx N] --write PATH [--write PATH ...]
#                      [--read PATH ...] [--repo DIR] [--edit-format diff|whole]
#                      [--language English] [--map-tokens 0] [--timeout 0] [--think true|false|low|medium|high]
#                      [--fix-cmd CMD] [--test-cmd CMD] [--test-dir DIR] [--out DIR] [--lang js|php|none]
#                      [--backend splash|ollama|mlx|openai] [--ds4-dir DIR] [--keep-server]
#                      [--agent aider|pi] [--max-turns 40] [--red-lint-ok RULE,RULE]
#                      [--sampling "temperature=1 top_p=1 top_k=0 min_p=0"]
#
# --agent pi drives the model with pi (tools read, grep, find, ls, edit, write; no bash) instead
# of aider: it reads more of the repo on its own and never drops a reply's edits, at more turns
# and time; --max-turns stops it (default 40), --think, --edit-format and --map-tokens are
# aider's only. For tests aider measured as good or better (references/lessons.md); pi is
# there for briefs that change code.
# PATHs are relative to the repo root (./ and an absolute path inside the repo are accepted and
# made relative; a path outside the repo stops the run, exit 2). With no --backend, the backend is
# splash when --model is not given or names a .gguf file, ollama otherwise (a folder holding a
# GGUF needs --backend splash). The default is
# --backend splash with the Muse Glimmer 1.5 30B Q4_K_M GGUF and its assistant draft (window
# 393216, thinking on at effort max, Splash's sampling for the family, whole edit format; see
# --backend splash). The qwen4-35B-A3B abliterated UD-Q4_K_XL GGUF runs with --model PATH: about
# 1.5x faster, but it broke half its runs where Muse broke none (2026-12, three tasks, two rounds).
# --backend splash: NAME is the GGUF file (the first shard of a split one; default
# $SPLASH_MODEL_DIR, else the one in ~/models/gguf that scripts/splash_server.sh names), served
# by `splash serve` on 127.0.0.1:$SPLASH_PORT (default 8001) with the model's draft
# ($SPLASH_DRAFT; the replies are the model's, decoded faster) and a
# window of --num-ctx (default 393216). The run talks to it as openai/local/<name>. When the
# server does not answer, the run starts it once it has its GPU turn and stops it when it ends
# (--keep-server keeps it); a server already answering with that model is used and left
# running (its window must equal --num-ctx), one serving another model stops the run (exit 2).
# Thinking is the model's, so --think is refused; a qwen4 model gets temperature 1.0, top_p 0.95,
# top_k 20, min_p 0, another model Splash's default for its family (--sampling replaces both).
# Missing model or draft files stop the run before the GPU wait (exit 2), with the commands that
# fetch them. Ollama serves the qwen4 GGUF with --backend ollama --model
# qwen4-35b-a3b-abl-ud:q4_k_xl, at about half the speed and 8 GB more memory. --backend mlx: NAME is the folder of an MLX model (default
# $MLX_MODEL; there is no default model), served by mlx_vlm.server on 127.0.0.1:$MLX_PORT (default 8080) with --max-tokens 262144 and
# --enable-thinking (scripts/mlx_server.sh). When the server does not answer, the run starts it
# once it has its GPU turn and stops it when it ends (--keep-server keeps it); a server already
# answering with that model is used and left running, one holding another model stops the run
# (exit 2). Thinking is the server's, so --think is refused; sampling defaults to temperature 1.0,
# top_p 0.95, top_k 20, min_p 0 (--sampling replaces it); --num-ctx defaults to 262144.
# --backend ollama: NAME is the Ollama model
# (default qwen4-35b-a3b-abl-ud:q4_k_xl, with --num-ctx 262144 and, with aider, --think true;
# a qwen4 model gets qwen4's sampling as with splash);
# the script talks to it as ollama_chat/NAME with num_ctx pinned, so Ollama never reloads it with a different window; --think is sent to Ollama as is
# (aider's --reasoning-effort reaches Ollama only as true/false). --backend openai: NAME is the
# model id or alias the server at OPENAI_API_BASE serves (e.g. qwen3.8-flash-next-nothink on
# ds4), as openai/NAME; the window is the server's own (--num-ctx must equal it; checked when the
# server reports context_length), thinking is chosen by the alias, and --think is refused.
# --ds4-dir DIR (with --backend openai; OPENAI_API_BASE defaults to http://127.0.0.1:8000/v1):
# when the server does not answer, start it from that ds4 checkout with scripts/ds4_server.sh,
# with --ctx equal to --num-ctx, and stop it when the run ends (--keep-server keeps it). A
# server already answering is used and left running.
# Before the model loads, the run waits for its turn on the GPU (scripts/gpu_turn.sh): behind
# the other runs of both skills, then until no other program holds the GPU. It starts by itself
# when the GPU is free; the stage says what it waits for.
# --test-dir is the folder --test-cmd and --fix-cmd run in (their cwd, relative to the repo
# root; default the root), not the folder of the tests: with --test-cmd 'vendor/bin/phpunit
# ...' it is the folder that holds vendor/. A command whose first word does not resolve there
# stops the run before it starts (exit 2).
# --fix-cmd runs in --test-dir after the model and before the guard (e.g. prettier and eslint
# --fix on the test files): an edit it makes outside --write is undone too. --red-lint-ok lists
# lint rules whose errors RED expects and GREEN removes (no-confusing-void-expression while the
# function under test still returns void): not counted as errors left after --fix-cmd.
# The brief's list of the files the model may edit (the template's "You may edit ONLY these
# files:" line, or a line starting "Files:") must be the --write files: a brief written for
# another run of a split task stops the run before it starts (exit 2).
# Writes into OUT (default: a new folder under ~/.local/state/local-test-writer/runs/): a copy
# of the brief, aider's chat and LLM history, run.log, the guard's findings, the test output
# and report.md. A run always goes to the end: nothing it finds stops it. Every problem (edits
# undone by the guard, placeholders, reasoning in comments, a file that does not parse, aider
# failing, no test added, an existing test changed) is a line under "Findings" in report.md,
# and the script exits 0 once the report is written; the supervisor fixes them. Expected facts
# (a --write file dirty before the run, one not named like a test file, a SEARCH block the model
# fixed on aider's retry) go under "Notes": reported, not counted by review_stats.py. One
# failure is fatal and fails fast: an edit outside --write (by the model or by --fix-cmd). A
# watcher stops aider within seconds, the repo goes back as it was before the run, report.md
# says FAILED, and the script exits 3. It exits 2 when no run can start
# (bad arguments, the model not in Ollama). Any other exit code is a bug of this script:
# report.md says RUNNER ERROR, with the line that failed. --timeout: seconds before aider is
# stopped; 0 (the default) never stops it. --lang picks the language profile in lang/
# (default: the profile whose LANG_EXT lists the first --write file's extension); with none,
# the test count and the parse check are off and only the generic placeholder words are scanned.
# aider answers in the system locale's language unless told otherwise; --language defaults to
# English. With --message-file aider sends one message and exits after the reply, so the brief
# must ask for the edits in that reply. It prints OUT when it starts; follow_run.sh follows the
# latest run live (stage, streamed reply, report).
set -euo pipefail

# The whole body is one { ...; } group: bash reads it to the closing brace before running any of
# it, so editing this file while a run is going cannot break that run (bash otherwise reads a
# script as it runs it). The group ends with exit, so nothing after it is ever read.
{
usage() { awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0" >&2; exit 2; }

BRIEF='' MODEL='' NUM_CTX='' REPO='' LANGUAGE=English EDIT_FORMAT='' MAP_TOKENS=0 TIMEOUT=0
TEST_CMD='' TEST_DIR='' OUT='' THINK='' FIX_CMD='' TEST_LANG='' BACKEND=''
DS4_DIR='' KEEP_SERVER=no SERVER_STARTED=no AGENT=aider MAX_TURNS=40 RED_LINT_OK='' SAMPLING=''
FINDINGS=()  # problems the review fixes: review_stats.py counts them
NOTES=()     # expected facts of the run, reported apart: not counted, no effect on the status
SCRIPT_DIR=$(cd "$(dirname -- "$0")" && pwd -P)
WRITE=() READ=()
while [ $# -gt 0 ]; do
  # An option given last with no value: say so, instead of bash's "unbound variable".
  case $1 in
    --keep-server | --help) ;;
    --*) [ $# -ge 2 ] || { echo "$1 needs a value" >&2; exit 2; } ;;
  esac
  case $1 in
    --brief) BRIEF=$2; shift 2 ;;
    --model) MODEL=$2; shift 2 ;;
    --num-ctx) NUM_CTX=$2; shift 2 ;;
    --write) WRITE+=("$2"); shift 2 ;;
    --read) READ+=("$2"); shift 2 ;;
    --repo) REPO=$2; shift 2 ;;
    --edit-format) EDIT_FORMAT=$2; shift 2 ;;
    --language) LANGUAGE=$2; shift 2 ;;
    --map-tokens) MAP_TOKENS=$2; shift 2 ;;
    --timeout) TIMEOUT=$2; shift 2 ;;
    --test-cmd) TEST_CMD=$2; shift 2 ;;
    --test-dir) TEST_DIR=$2; shift 2 ;;
    --out) OUT=$2; shift 2 ;;
    --think) THINK=$2; shift 2 ;;
    --fix-cmd) FIX_CMD=$2; shift 2 ;;
    --lang) TEST_LANG=$2; shift 2 ;;
    --backend) BACKEND=$2; shift 2 ;;
    --ds4-dir) DS4_DIR=$2; shift 2 ;;
    --keep-server) KEEP_SERVER=yes; shift ;;
    --agent) AGENT=$2; shift 2 ;;
    --max-turns) MAX_TURNS=$2; shift 2 ;;
    --red-lint-ok) RED_LINT_OK=$2; shift 2 ;;
    --sampling) SAMPLING=$2; shift 2 ;;
    *) usage ;;
  esac
done
# No --backend: Splash for the default model or a GGUF file, Ollama for a model name.
BACKEND_NOTE=''
if [ -z "$BACKEND" ]; then
  case $MODEL in '' | *.[gG][gG][uU][fF]) BACKEND=splash ;; *) BACKEND=ollama ;; esac
  BACKEND_NOTE=" (the default backend; pass --backend ollama for --think)"
fi
# The default model: Muse Glimmer 1.5 30B Q4_K_M on Splash (393216-token window); on Ollama,
# qwen4-35B-A3B (an abliterated build of Unsloth's dynamic UD-Q4_K_XL GGUF, 262144-token window),
# with thinking on. --backend mlx has no default model (pass the folder, or set MLX_MODEL); its window
# defaults to the server's 262144.
# Splash: SPLASH_GGUF is the file (empty: splash_server.sh's default), MODEL the id it serves.
SPLASH_GGUF=''
if [ "$BACKEND" = splash ]; then
  SPLASH_GGUF=${MODEL:-${SPLASH_MODEL_DIR:-}} NUM_CTX=${NUM_CTX:-393216}
  # Absolute: the server starts later, from another folder.
  case $SPLASH_GGUF in "~/"*) SPLASH_GGUF=$HOME/${SPLASH_GGUF#"~/"} ;; esac
  if [ -d "$SPLASH_GGUF" ]; then SPLASH_GGUF=$(cd "$SPLASH_GGUF" && pwd)
  elif [ -f "$SPLASH_GGUF" ]; then SPLASH_GGUF=$(cd "$(dirname "$SPLASH_GGUF")" && pwd)/$(basename "$SPLASH_GGUF"); fi
  bash "$SCRIPT_DIR/splash_server.sh" check ${SPLASH_GGUF:+--model-dir "$SPLASH_GGUF"} || exit 2
  MODEL=$(bash "$SCRIPT_DIR/splash_server.sh" name ${SPLASH_GGUF:+--model-dir "$SPLASH_GGUF"})
elif [ "$BACKEND" = ollama ] && [ -z "$MODEL" ]; then
  MODEL=qwen4-35b-a3b-abl-ud:q4_k_xl NUM_CTX=${NUM_CTX:-262144}
  # pi refuses --think (its model thinks or not by itself), so only aider gets thinking on.
  [ "$AGENT" != aider ] || THINK=${THINK:-true}
elif [ "$BACKEND" = mlx ]; then
  MODEL=${MODEL:-${MLX_MODEL:-}} NUM_CTX=${NUM_CTX:-262144}
  [ -n "$MODEL" ] || { echo "--backend mlx has no default model: pass --model DIR or set MLX_MODEL" >&2; exit 2; }
fi
# qwen4 writes a new file whole even when asked for SEARCH/REPLACE blocks, and aider then applies
# nothing (measured 2026-12): a qwen4 model gets the whole edit format unless --edit-format says;
# so does Muse Glimmer, measured with it only.
if [ -z "$EDIT_FORMAT" ]; then
  case $MODEL in *qwen4* | *muse-glimmer*) EDIT_FORMAT=whole ;; *) EDIT_FORMAT=diff ;; esac
fi
[ -n "$BRIEF" ] && [ -n "$MODEL" ] && [ -n "$NUM_CTX" ] && [ ${#WRITE[@]} -gt 0 ] || usage
# Numbers: checked here, so a typo exits 2 instead of failing later as a runner error.
is_count() { case $2 in '' | *[!0-9]*) echo "$1: a whole number, not '$2'" >&2; exit 2 ;; esac; }
is_count --num-ctx "$NUM_CTX"; is_count --timeout "$TIMEOUT"; is_count --map-tokens "$MAP_TOKENS"
is_count --max-turns "$MAX_TURNS"
# --sampling "temperature=T top_p=P ...": the model's own sampling, sent with every request (aider
# alone sends temperature 0, and a thinking model decoded greedily can repeat one passage until
# the reply-loop check stops it). temperature goes to aider's use_temperature, every other key
# to the request as is (Ollama reads top_k, min_p, repeat_penalty from it). It replaces the
# default the script picks for a qwen4 model on Ollama or Splash, for --backend mlx and for a ds4 reasoner alias.
# aider only.
SAMPLING_TEMP='' SAMPLING_EXTRA=()
for kv in $SAMPLING; do
  v=${kv#*=}; v=${v#-}  # a number, negative too (presence_penalty=-0.5)
  case $kv in =* | *=*=* | *=) v=x ;; *=*) ;; *) v=x ;; esac
  case $v in '' | *[!0-9.]*) echo "--sampling: KEY=NUMBER pairs, not '$kv'" >&2; exit 2 ;; esac
  case $kv in
    temperature=*) SAMPLING_TEMP=${kv#*=} ;;
    *) SAMPLING_EXTRA+=("${kv%%=*}: ${kv#*=}") ;;
  esac
done
# Without temperature aider still sends temperature 0: the greedy decoding this flag avoids.
[ -z "$SAMPLING" ] || [ -n "$SAMPLING_TEMP" ] || { echo "--sampling needs temperature=T (aider sends temperature 0 without it)" >&2; exit 2; }
[ -z "$SAMPLING" ] || [ "$AGENT" = aider ] || { echo "--sampling works with --agent aider only" >&2; exit 2; }
NUM_CTX=$((10#$NUM_CTX)) TIMEOUT=$((10#$TIMEOUT)) MAX_TURNS=$((10#$MAX_TURNS))
[ "$NUM_CTX" -gt 0 ] || { echo "--num-ctx: above 0" >&2; exit 2; }
case $BACKEND in
  ollama) PROVIDER=ollama_chat ;;
  mlx)
    PROVIDER=openai
    [ -z "$THINK" ] || { echo "--think does nothing with --backend mlx: mlx_server.sh starts the server with thinking on" >&2; exit 2; }
    [ -z "$DS4_DIR" ] || { echo "--ds4-dir needs --backend openai" >&2; exit 2; }
    # The server names the model by its folder, as given at start: one spelling, absolute.
    case $MODEL in "~/"*) MODEL=$HOME/${MODEL#"~/"} ;; esac
    [ -f "$MODEL/config.json" ] || { echo "--model $MODEL: not an MLX model folder (no config.json)" >&2; exit 2; }
    MODEL=$(cd "$MODEL" && pwd)
    MLX_PORT=${MLX_PORT:-8080}
    case $MLX_PORT in '' | *[!0-9]*) echo "MLX_PORT: a port number, not '$MLX_PORT'" >&2; exit 2 ;; esac
    export MLX_PORT OPENAI_API_BASE=http://127.0.0.1:$MLX_PORT/v1
    export OPENAI_API_KEY=${OPENAI_API_KEY:-local} ;;
  splash)
    PROVIDER=openai
    [ -z "$THINK" ] || { echo "--think does nothing with --backend splash$BACKEND_NOTE: thinking is the model's (on for qwen4 and Muse Glimmer)" >&2; exit 2; }
    [ -z "$DS4_DIR" ] || { echo "--ds4-dir needs --backend openai" >&2; exit 2; }
    SPLASH_PORT=${SPLASH_PORT:-8001}
    case $SPLASH_PORT in '' | *[!0-9]*) echo "SPLASH_PORT: a port number, not '$SPLASH_PORT'" >&2; exit 2 ;; esac
    # The server starts with the run's window.
    export SPLASH_PORT SPLASH_CTX=$NUM_CTX OPENAI_API_BASE=http://127.0.0.1:$SPLASH_PORT/v1
    export OPENAI_API_KEY=${OPENAI_API_KEY:-local} ;;
  openai)
    PROVIDER=openai
    if [ -n "$THINK" ]; then
      echo "--think does nothing with --backend openai: thinking is chosen by the model alias" >&2
      echo "(on ds4: <model>-nothink turns it off, <model>-reasoner on)" >&2
      exit 2
    fi
    [ -n "$DS4_DIR" ] && export OPENAI_API_BASE=${OPENAI_API_BASE:-http://127.0.0.1:8000/v1}
    [ -n "${OPENAI_API_BASE:-}" ] || { echo "--backend openai needs OPENAI_API_BASE (e.g. http://127.0.0.1:8000/v1)" >&2; exit 2; }
    export OPENAI_API_KEY=${OPENAI_API_KEY:-local} ;;
  *) echo "--backend: splash, ollama, mlx or openai, not $BACKEND" >&2; exit 2 ;;
esac
[ -z "$DS4_DIR" ] || [ "$BACKEND" = openai ] || { echo "--ds4-dir needs --backend openai" >&2; exit 2; }
case $AGENT in
  aider) ;;
  pi)
    [ "$BACKEND" != mlx ] || { echo "--agent pi with --backend mlx: not supported (pi sends no sampling, and the server's own is untested); use aider or another backend" >&2; exit 2; }
    command -v pi > /dev/null || { echo "--agent pi: no pi on PATH (npm install -g --ignore-scripts @earendil-works/pi-coding-agent)" >&2; exit 2; }
    [ -z "$THINK" ] || { echo "--think works with --agent aider only: with pi, pick a model or alias that thinks or not" >&2; exit 2; }
    [ "$MAX_TURNS" -gt 0 ] || { echo "--max-turns: above 0" >&2; exit 2; } ;;
  *) echo "--agent: aider or pi, not $AGENT" >&2; exit 2 ;;
esac
[ -f "$BRIEF" ] || { echo "--brief $BRIEF: no such file" >&2; exit 2; }
BRIEF=$(cd "$(dirname -- "$BRIEF")" && pwd)/$(basename "$BRIEF")
REPO=$(git -C "${REPO:-.}" rev-parse --show-toplevel)
# --write and --read paths in one form, relative to the repo root (no ./, no .., an absolute path
# inside the repo made relative): the watcher, the guard and pi_guard.ts compare them as strings
# with git's paths, so ./a and a must be the same path.
norm_paths() {
  python3 - "$REPO" "$@" <<'PY'
import os, sys
repo = os.path.realpath(sys.argv[1])
for p in sys.argv[2:]:
    q = p
    if os.path.isabs(q):
        head, tail = os.path.split(os.path.normpath(q))
        q = os.path.relpath(os.path.join(os.path.realpath(head), tail), repo)
    q = os.path.normpath(q)
    if q in (".", "..") or q.startswith("../") or os.path.isabs(q) or "\n" in q:
        sys.exit(f"{p}: not a file path inside the repo ({repo})")
    print(q)
PY
}
paths=$(norm_paths "${WRITE[@]}") || exit 2
WRITE=(); while IFS= read -r p; do WRITE+=("$p"); done <<< "$paths"
if [ ${#READ[@]} -gt 0 ]; then
  paths=$(norm_paths "${READ[@]}") || exit 2
  READ=(); while IFS= read -r p; do READ+=("$p"); done <<< "$paths"
fi
# The brief's own list of editable files against --write: the model edits what the brief names,
# and a file it names outside --write fails the run at the guard, after the whole model run.
brief_list() {
  python3 - "$BRIEF" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
for i, line in enumerate(lines):
    hit = re.search(r"You may edit ONLY these files:\s*(.*)|^\s*[-*]?\s*Files:\s*(.*)", line)
    if not hit:
        continue
    text = hit.group(1) if hit.group(1) is not None else hit.group(2)
    # A list that wraps: the indented lines below that start no new item carry it on.
    for more in lines[i + 1:]:
        if not more[:1].isspace() or not more.strip() or more.strip()[0] in "-*#":
            break
        text += " " + more.strip()
    # The list ends with its sentence: a file named after it is no file to edit. An aside in
    # parentheses ("(both new)") names no file either.
    text = re.sub(r"\([^()`]*\)", " ", text)
    text = re.split(r"\.(?:\s|$)", text)[0]
    names = re.findall(r"`([^`]+)`", text)
    if not names:
        names = [w for w in re.split(r"[,\s]+", text) if w and w.lower() != "and"]
    print("\n".join(names))
    break
PY
}
brief_files=$(brief_list)
if [ -z "$brief_files" ]; then
  echo "note: the brief has no list of the files to edit (\"You may edit ONLY these files:\" or \"Files:\")" >&2
else
  bf=(); while IFS= read -r p; do [ -n "$p" ] && bf+=("$p"); done <<< "$brief_files"
  paths=$(norm_paths "${bf[@]}") || exit 2
  only_brief=$(comm -23 <(sort -u <<< "$paths") <(printf '%s\n' "${WRITE[@]}" | sort -u))
  only_write=$(comm -13 <(sort -u <<< "$paths") <(printf '%s\n' "${WRITE[@]}" | sort -u))
  if [ -n "$only_brief$only_write" ]; then
    echo "the brief's files to edit and --write differ (a brief written for another run?):" >&2
    [ -n "$only_brief" ] && echo "  in the brief, not in --write: $(tr '\n' ' ' <<< "$only_brief")" >&2
    [ -n "$only_write" ] && echo "  in --write, not in the brief: $(tr '\n' ' ' <<< "$only_write")" >&2
    exit 2
  fi
fi
# Run registry, so a run can be found and followed while it works (scripts/follow_run.sh):
# STATE/current points at the latest run, STATE/runs.tsv has one start and one end line per run,
# OUT/stage names the step under way and OUT/pid this script's pid. OUT defaults to
# STATE/runs/<date>-<time>-<brief name>, which survives a reboot (a temp dir does not), and
# holds a copy of the brief, so a past run can be read again in full. STATE is named after this
# skill's folder, as in ds4_server.sh; follow_run.sh reads the state folders of both skills.
STATE=${LTW_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/$(basename "$(dirname -- "$SCRIPT_DIR")")}
mkdir -p "$STATE"
OUT=${OUT:-$STATE/runs/$(date +%Y%m%d-%H%M%S)-$(basename "$BRIEF" .md)}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd -P)
# An --out folder inside the repo that git does not ignore: the guard would take the run's own
# files for edits outside --write.
case $OUT/ in
  "$REPO"/*) git -C "$REPO" check-ignore -q "$OUT" ||
    { echo "--out $OUT is inside the repo and not ignored by git: put it outside, or in an ignored folder" >&2; exit 2; } ;;
esac
cp "$BRIEF" "$OUT/brief.md" 2>/dev/null || true  # same file when the brief is already OUT/brief.md
cd "$REPO"
echo $$ > "$OUT/pid"
stage() { echo "$1" > "$OUT/stage"; }
stage starting
ln -sfn "$OUT" "$STATE/current"
printf '%s\tstart\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" $$ "$MODEL" "$REPO" "$OUT" >> "$STATE/runs.tsv"
# Any exit but 0, 2 and 3 is a bug in this script (set -e stopped it): report.md says so, with
# the command the EXIT trap sees and its line, so the run does not look finished. (An ERR trap
# would not do: bash 3.2, macOS's, does not run it when pipefail fails a pipeline.) Inside the
# { } group bash 3.2 gives every command the group's last line as $LINENO, so the line is found
# by the command's text in this file.
on_exit() {
  local ec=$1 cmd=$2 line
  line=$(grep -n -F -- "${cmd%%$'\n'*}" "$0" 2> /dev/null | cut -d: -f1 | head -3 | tr '\n' ' ')
  case $ec in
    0) stage "done 0" ;;
    # Exit 2 before any report: a bad argument or setup, found after the run was registered.
    2) if [ -f "$OUT/report.md" ]; then stage "done 2"
       else stage "stopped before the model (exit 2): the reason is in the runner's output"; fi ;;
    3) stage "failed: edit outside --write (exit 3)" ;;
    *)
      stage "runner error (exit $ec)"
      {
        echo "# local-test-writer run: RUNNER ERROR (exit $ec)"
        echo
        echo "The runner stopped on a bug of its own, not on anything the model did:"
        echo "run_aider_tests.sh line ${line:-?}: $cmd"
        echo
        echo "Report it with this file and status-before.txt; nothing after that line ran."
      } > "$OUT/report.md"
      echo "runner error (exit $ec): $OUT/report.md" >&2 ;;
  esac
  printf "%s\tend\t%s\texit %s\t\t%s\n" "$(date "+%F %T")" $$ "$ec" "$OUT" >> "$STATE/runs.tsv"
  if [ "$SERVER_STARTED" = yes ] && [ "$KEEP_SERVER" = no ]; then
    if [ "$BACKEND" = mlx ]; then
      LTW_STATE_DIR=$STATE bash "$SCRIPT_DIR/mlx_server.sh" down --only-started >&2 || true
    elif [ "$BACKEND" = splash ]; then
      LTW_STATE_DIR=$STATE bash "$SCRIPT_DIR/splash_server.sh" down --only-started >&2 || true
    else
      LTW_STATE_DIR=$STATE bash "$SCRIPT_DIR/ds4_server.sh" down --only-started >&2 || true
    fi
  fi
  # The GPU goes to the next run in the queue only now, with the server stopped.
  bash "$SCRIPT_DIR/gpu_turn.sh" release --pid $$
}
trap 'on_exit $? "$BASH_COMMAND"' EXIT
FOLLOW=$(command -v lmw-log || echo "bash $SCRIPT_DIR/follow_run.sh   (short name: bash $SCRIPT_DIR/install_lmw_log.sh)")
echo "out:    $OUT" >&2
echo "log:    $OUT/run.log   (the reply as it streams; latest run: $STATE/current/run.log)" >&2
echo "follow: $FOLLOW" >&2

# Language profile: TEST_RE, PLACEHOLDER_RE and PARSE_RE for this language (lang/<name>.sh);
# without --lang, the profile whose LANG_EXT lists the first --write file's extension.
[ -n "$TEST_LANG" ] || TEST_LANG=$(python3 "$SCRIPT_DIR/testnames.py" profile "${WRITE[0]}")
# A --write file not named like a test (test-guard's naming rules): the guard lets the model
# edit it, so a source file there is open to the model.
while IFS= read -r p; do
  [ -n "$p" ] || continue
  NOTES+=("--write $p is not named like a test file: the model was free to edit it")
  echo "note: --write $p is not named like a test file; the model may edit it" >&2
done <<< "$(python3 "$SCRIPT_DIR/testnames.py" check "${WRITE[@]}" || true)"
LANG_LABEL="none (no profile for .${WRITE[0]##*.})" TEST_RE='' PLACEHOLDER_RE='' PARSE_RE=''
COUNT_TESTS=''  # splitter: count with review_stats.py --count-new instead of TEST_RE
FIX_ERROR_RE='' FIX_EXPECTED_RE=''
if [ "$TEST_LANG" != none ]; then
  if [ -f "$SCRIPT_DIR/lang/$TEST_LANG.sh" ]; then
    # shellcheck source=/dev/null
    . "$SCRIPT_DIR/lang/$TEST_LANG.sh"
  else
    FINDINGS+=("no language profile lang/$TEST_LANG.sh: test count and parse check off")
    TEST_LANG=none
  fi
fi

if [ "$BACKEND" = ollama ]; then
  ollama show "$MODEL" > /dev/null || { echo "model $MODEL not in ollama list" >&2; exit 2; }
  # pi talks to Ollama's OpenAI endpoint, which cannot set num_ctx per request: the model's own
  # num_ctx (a variant from make_ctx_variant.sh) must be the window, or Ollama cuts the prompt.
  if [ "$AGENT" = pi ]; then
    model_ctx=$(ollama show "$MODEL" --parameters 2> /dev/null | awk '$1 == "num_ctx" { print $2 }' || true)
    if [ "$model_ctx" != "$NUM_CTX" ]; then
      echo "--agent pi with Ollama: $MODEL pins num_ctx ${model_ctx:-(none)}, not --num-ctx $NUM_CTX." >&2
      echo "pi cannot set the window per request: use a variant that pins it (scripts/make_ctx_variant.sh)" >&2
      echo "and pass its num_ctx as --num-ctx." >&2
      exit 2
    fi
  fi
fi

# --test-cmd and --fix-cmd run in --test-dir: their first word must resolve there (a path from
# that folder, or a command on PATH), or the run would end with exit 127 after the model.
RUN_DIR=${TEST_DIR:-.}
[ -d "$RUN_DIR" ] || { echo "--test-dir $TEST_DIR: no such folder under the repo root" >&2; exit 2; }
for c in "$TEST_CMD" "$FIX_CMD"; do
  [ -n "$c" ] || continue
  read -r first _ <<< "$c"
  case $first in
    *=*) continue ;;  # VAR=value cmd: not checked
    /*) [ -x "$first" ] || { echo "'$first' is not an executable" >&2; exit 2; } ;;
    */*) if [ ! -x "$RUN_DIR/$first" ]; then
           echo "'$first' is not an executable under --test-dir ${TEST_DIR:-(repo root)}: --test-dir is where the command runs (its cwd), not the tests' folder" >&2
           exit 2
         fi ;;
    *) command -v "$first" > /dev/null || { echo "'$first' (first word of a command) is not on PATH" >&2; exit 2; } ;;
  esac
done

# The GPU: queue behind the other runs of both skills and wait until it is free, then go on with
# no one to ask (scripts/gpu_turn.sh; the EXIT trap above releases the turn). A server on another
# machine uses its own GPU: gpu_turn.sh takes no turn for it. The checks above need no GPU, so a
# wrong argument stops the run before the wait.
ds4_port=$(sed -n 's#^[a-z]*://[^:/]*:\([0-9][0-9]*\).*#\1#p' <<< "${OPENAI_API_BASE:-}")
ds4_port=${ds4_port:-8000}
# OPENAI_API_BASE names the ds4 port only with --backend openai (with mlx or splash it is theirs).
[ "$BACKEND" = openai ] || ds4_port=${DS4_PORT:-8000}
gpu=(--for ds4 --api-base "${OPENAI_API_BASE:-}")
[ "$BACKEND" = ollama ] && gpu=(--for ollama)
[ "$BACKEND" = mlx ] && gpu=(--for mlx --api-base "$OPENAI_API_BASE")
[ "$BACKEND" = splash ] && gpu=(--for splash --api-base "$OPENAI_API_BASE")
stage 'waiting for the GPU'
DS4_PORT=$ds4_port bash "$SCRIPT_DIR/gpu_turn.sh" take "${gpu[@]}" --pid $$ --stage "$OUT/stage" >&2 ||
  { echo "gpu_turn.sh failed (above)" >&2; exit 2; }
# --ds4-dir: start the server when it does not answer (it is stopped by the EXIT trap above).
if [ -n "$DS4_DIR" ] && ! curl -sf -m 5 "$OPENAI_API_BASE/models" > /dev/null; then
  stage 'starting ds4'
  SERVER_STARTED=yes
  DS4_PORT=$ds4_port DS4_CTX=$NUM_CTX LTW_STATE_DIR=$STATE \
    bash "$SCRIPT_DIR/ds4_server.sh" up --dir "$DS4_DIR" >&2 || { echo "ds4 did not start (see above)" >&2; exit 2; }
fi

# --backend mlx: start the server when it does not answer (it is stopped by the EXIT trap above).
# It must hold MODEL: a request naming a model it does not hold makes it unload its own.
if [ "$BACKEND" = mlx ]; then
  # The server counts as this run's (the EXIT trap stops it) only when `up` says it started
  # one: a server that answered slowly may be another run's, kept with --keep-server.
  stage 'starting or checking mlx_vlm.server'
  up_rc=0
  LTW_STATE_DIR=$STATE bash "$SCRIPT_DIR/mlx_server.sh" up --model "$MODEL" 2>&1 | tee "$OUT/mlx-up.txt" >&2 || up_rc=$?
  if grep -q '^started pid ' "$OUT/mlx-up.txt"; then SERVER_STARTED=yes; fi
  [ "$up_rc" = 0 ] || { echo "mlx_vlm.server did not start or holds another model (see above)" >&2; exit 2; }
  [ "$(bash "$SCRIPT_DIR/mlx_server.sh" model)" = "$MODEL" ] ||
    { echo "mlx_vlm.server at $OPENAI_API_BASE does not hold $MODEL" >&2; exit 2; }
  echo "mlx log: $(bash "$SCRIPT_DIR/mlx_server.sh" log)" >&2
fi

# --backend splash: start the server when it does not answer (it is stopped by the EXIT trap
# above). A server already answering must serve MODEL with the run's window.
if [ "$BACKEND" = splash ]; then
  # The server counts as this run's only when `up` says it started one (as with mlx).
  stage 'starting or checking Splash'
  up_rc=0
  LTW_STATE_DIR=$STATE bash "$SCRIPT_DIR/splash_server.sh" up ${SPLASH_GGUF:+--model-dir "$SPLASH_GGUF"} 2>&1 | tee "$OUT/splash-up.txt" >&2 || up_rc=$?
  if grep -q '^started pid ' "$OUT/splash-up.txt"; then SERVER_STARTED=yes; fi
  [ "$up_rc" = 0 ] || { echo "Splash did not start or serves another model (see above)" >&2; exit 2; }
  server_ctx=$(curl -sf -m 5 "$OPENAI_API_BASE/models" | python3 -I -c 'import json, sys; print((json.load(sys.stdin).get("data") or [{}])[0].get("context_length", ""))' 2> /dev/null || true)
  [ -n "$server_ctx" ] || { echo "no window in $OPENAI_API_BASE/models: is Splash answering? (splash_server.sh status)" >&2; exit 2; }
  [ "$server_ctx" = "$NUM_CTX" ] ||
    { echo "--num-ctx $NUM_CTX, but the Splash server's window is $server_ctx: pass --num-ctx $server_ctx, or stop it (splash_server.sh down)" >&2; exit 2; }
  echo "Splash log: $(bash "$SCRIPT_DIR/splash_server.sh" log)" >&2
fi

if [ "$BACKEND" = openai ]; then
  # The server lists its models; an alias is a listed id with a suffix (-nothink) or an org
  # prefix (org/id).
  # Each line: the id, then the window the server reports for it (ds4 does; empty otherwise).
  ids=$(curl -sf "$OPENAI_API_BASE/models" | python3 -c 'import json,sys; [print("%s\t%s" % (m["id"], m.get("context_length", ""))) for m in json.load(sys.stdin).get("data", [])]') ||
    { echo "no answer from $OPENAI_API_BASE/models: is the server running?" >&2; exit 2; }
  known='' server_ctx=''
  while IFS=$'\t' read -r id ctx; do
    [ -z "$id" ] && continue
    case $MODEL in "$id" | "$id"-* | */"$id" | */"$id"-*) known=yes; server_ctx=$ctx ;; esac
  done <<< "$ids"
  [ -n "$known" ] || { echo "model $MODEL not served at $OPENAI_API_BASE (it lists: $(cut -f1 <<< "$ids" | tr '\n' ' '))" >&2; exit 2; }
  if [ -n "$server_ctx" ] && [ "$server_ctx" != "$NUM_CTX" ]; then
    echo "--num-ctx $NUM_CTX, but the server's window is $server_ctx: pass --num-ctx $server_ctx" >&2
    exit 2
  fi
  # The live server's log (its speed lines), whichever skill started the server.
  [ -n "$DS4_DIR" ] || pgrep -x ds4-server > /dev/null && echo "ds4 log: $(bash "$SCRIPT_DIR/ds4_server.sh" log)" >&2
fi


# Each --write file as it was before the run: tests.diff is measured from it, so a file with
# uncommitted changes still gives only the model's lines.
for f in "${WRITE[@]}"; do
  [ -n "$(git --literal-pathspecs status --porcelain -- "$f")" ] &&
    NOTES+=("$f had uncommitted changes before the run (tests.diff is measured from before/)")
  if [ -f "$f" ]; then mkdir -p "$OUT/before/$(dirname -- "$f")"; cp -- "$f" "$OUT/before/$f"; fi
done
# git_status: one "XY path" line per changed path. -z leaves names as they are (git quotes a
# name with a space, a quote or a non-ASCII character otherwise); the second path of a rename or
# copy is dropped.
git_status() { git status --porcelain=v1 -z -uall | perl -0ne 'chomp; if ($s) { $s = 0; next } print "$_\n"; $s = 1 if /^[RC]/'; }
git_status | sort > "$OUT/status-before.txt"
# Files already dirty keep the same status line when edited again, so hash their content too: a
# line of dirty-before.sha missing later is a dirty file changed or deleted since.
hash_dirty() { cut -c4- "$OUT/status-before.txt" | while IFS= read -r p; do
  if [ -f "$p" ]; then printf '%s\0' "$p"; fi; done | xargs -0 shasum -a 256 -- 2> /dev/null | sort || true; }
hash_dirty > "$OUT/dirty-before.sha"
# A copy of each file outside --write that is already dirty, so the guard can put the user's
# uncommitted lines back if the model edits it (git checkout would drop them). A path that is
# dirty because it was deleted has no copy: the guard removes it again.
cut -c4- "$OUT/status-before.txt" | while IFS= read -r p; do
  is_write=no
  for f in "${WRITE[@]}"; do [ "$p" = "$f" ] && is_write=yes; done
  if [ $is_write = no ] && [ -f "$p" ]; then
    mkdir -p "$OUT/dirty-before/$(dirname -- "$p")"; cp -p -- "$p" "$OUT/dirty-before/$p"
  fi
done

# Model settings: no cost; with Ollama a pinned window and the chat format through Ollama's own
# renderer; an OpenAI-compatible server has its window and thinking fixed at its side.
{
  echo "- name: $PROVIDER/$MODEL"
  echo "  edit_format: $EDIT_FORMAT"
  echo "  use_repo_map: $([ "$MAP_TOKENS" = 0 ] && echo false || echo true)"
  # A thinking alias gets Qwen's sampling for thinking mode: aider alone sends temperature 0,
  # and a thinking model decoded greedily repeats one passage until the window is full. The
  # nothink alias stays greedy, as every measured test run was. --sampling replaces it.
  temp=$SAMPLING_TEMP extra=()
  [ "$BACKEND" = ollama ] && extra+=("num_ctx: $NUM_CTX")
  [ "$BACKEND" = ollama ] && [ -n "$THINK" ] && extra+=("think: $THINK")
  if [ -n "$SAMPLING" ]; then
    extra+=(${SAMPLING_EXTRA[@]+"${SAMPLING_EXTRA[@]}"})
  elif [ "$BACKEND" = mlx ] || { [[ $BACKEND == ollama || $BACKEND == splash ]] && [[ $MODEL == *qwen4* ]]; }; then
    # qwen4's card (and the mlx default): temperature 1.0 with thinking.
    temp=1.0 extra+=("top_p: 0.95" "top_k: 20" "min_p: 0")
  elif [ "$BACKEND" = splash ]; then
    # No temperature sent: Splash applies the family's published sampling.
    temp=false
  elif [ "$BACKEND" = openai ]; then case $MODEL in *reasoner*)
    temp=0.6 extra+=("top_p: 0.95" "top_k: 20" "min_p: 0") ;;
  esac; fi
  [ -n "$temp" ] && echo "  use_temperature: $temp"
  if [ ${#extra[@]} -gt 0 ]; then
    echo "  extra_params:"
    for e in "${extra[@]}"; do echo "    $e"; done
  fi
} > "$OUT/model-settings.yml"
cat > "$OUT/model-metadata.json" <<EOF
{"$PROVIDER/$MODEL": {"max_input_tokens": $NUM_CTX, "max_output_tokens": $([ "$BACKEND" = mlx ] && echo "${MLX_MAX_TOKENS:-262144}" || echo 16384),
  "input_cost_per_token": 0, "output_cost_per_token": 0,
  "litellm_provider": "$PROVIDER", "mode": "chat"}}
EOF
if [ "$BACKEND" = ollama ]; then
  MODEL_LINE="$MODEL on Ollama (num_ctx $NUM_CTX, think ${THINK:-model default})"
  [ -n "$SAMPLING" ] || [[ $MODEL != *qwen4* ]] || MODEL_LINE="$MODEL_LINE; sampling: temperature 1.0, top_p 0.95, top_k 20, min_p 0"
elif [ "$BACKEND" = splash ]; then
  MODEL_LINE="$MODEL on Splash at $OPENAI_API_BASE (window $NUM_CTX, thinking the model's)"
  if [ -z "$SAMPLING" ]; then
    if [[ $MODEL == *qwen4* ]]; then MODEL_LINE="$MODEL_LINE; sampling: temperature 1.0, top_p 0.95, top_k 20, min_p 0"
    else MODEL_LINE="$MODEL_LINE; sampling: Splash's default for the family"; fi
  fi
elif [ "$BACKEND" = mlx ]; then
  MODEL_LINE="$(basename "$MODEL") on mlx_vlm.server at $OPENAI_API_BASE (window $NUM_CTX, thinking on, replies up to ${MLX_MAX_TOKENS:-262144} tokens)"
  [ -n "$SAMPLING" ] || MODEL_LINE="$MODEL_LINE; sampling: temperature 1.0, top_p 0.95, top_k 20, min_p 0"
else
  MODEL_LINE="$MODEL on $OPENAI_API_BASE (window $NUM_CTX, the server's; thinking by the alias)"
  [ -n "$SAMPLING" ] || case $MODEL in *reasoner*) MODEL_LINE="$MODEL_LINE; sampling: temperature 0.6, top_p 0.95, top_k 20, min_p 0" ;; esac
fi
[ -z "$SAMPLING" ] || MODEL_LINE="$MODEL_LINE; sampling: $SAMPLING"

args=(--model "$PROVIDER/$MODEL" --model-settings-file "$OUT/model-settings.yml"
  --model-metadata-file "$OUT/model-metadata.json" --edit-format "$EDIT_FORMAT"
  --map-tokens "$MAP_TOKENS" --chat-language "$LANGUAGE" --message-file "$BRIEF" --yes-always
  --no-auto-commits --no-dirty-commits --no-gitignore --no-auto-lint --no-auto-test
  --no-suggest-shell-commands --no-detect-urls --no-restore-chat-history
  --analytics-disable --no-check-update --no-show-release-notes --no-fancy-input --no-pretty
  --chat-history-file "$OUT/chat.md" --input-history-file "$OUT/input.txt"
  --llm-history-file "$OUT/llm.txt")
# aider's API timeout (litellm's default is 600 s): a server that sends the whole reply at the end
# (Ollama's MLX runner, even when streaming) would be cut and asked again from the start. It
# follows --timeout; with none, a day.
args+=(--timeout "$([ "$TIMEOUT" -gt 0 ] && echo "$TIMEOUT" || echo 86400)")
for f in "${WRITE[@]}"; do args+=(--file "$f"); done
for f in ${READ[@]+"${READ[@]}"}; do args+=(--read "$f"); done

# Boundaries: a path is allowed when it is a --write file (aider's own cache aside).
is_allowed() {
  local f
  for f in "${WRITE[@]}"; do [ "$1" = "$f" ] && return 0; done
  case $1 in .aider*) return 0 ;; esac
  return 1
}
# Prints every path changed since the run started that is not allowed.
outside_changes() {
  local line path
  git_status > "$OUT/status-now.txt"
  comm -13 "$OUT/status-before.txt" <(sort "$OUT/status-now.txt") | while IFS= read -r line; do
    path=${line:3}; is_allowed "$path" || echo "$path"; done
  hash_dirty > "$OUT/dirty-now.sha"
  comm -23 "$OUT/dirty-before.sha" "$OUT/dirty-now.sha" | while IFS= read -r line; do
    path=${line:66}; is_allowed "$path" || echo "$path"; done
}

# aider runs through scripts/aider_entry.py, with aider's own Python: it declines "Add file to
# the chat?", which with --yes-always would drop the reply's edits for a second turn. When that
# Python cannot load aider (another install), plain aider runs and the auto-apply below covers.
AIDER_CMD=(aider) AIDER_ENTRY='plain aider'
aider_bin=$(command -v aider || true)
if [ -n "$aider_bin" ]; then
  read -r -a aider_py <<< "$(head -1 "$aider_bin" | sed -n 's/^#![[:space:]]*//p')"
  if [ ${#aider_py[@]} -gt 0 ] && "${aider_py[@]}" -c 'import aider.io, aider.main' 2> /dev/null; then
    AIDER_CMD=("${aider_py[@]}" "$SCRIPT_DIR/aider_entry.py") AIDER_ENTRY='aider_entry.py (file mentions declined)'
  fi
fi

# --agent pi: tools read, grep, find, ls, edit and write (no bash), its own config in OUT/pi-agent
# (the model only, no session, no context files, skills or extensions but pi_guard.ts, which
# refuses an edit outside --write and stops at --max-turns), every --write and --read file
# attached to the first message with the brief. pi_run.py keeps run.log readable as it streams.
if [ "$AGENT" = pi ]; then
  mkdir -p "$OUT/pi-agent"
  if [ "$BACKEND" = ollama ]; then pi_base=${OLLAMA_API_BASE:-http://127.0.0.1:11434}/v1 pi_key=ollama
  else pi_base=$OPENAI_API_BASE pi_key=$OPENAI_API_KEY; fi
  python3 - "$OUT/pi-agent/models.json" "$pi_base" "$pi_key" "$MODEL" "$NUM_CTX" <<'PY'
import json, sys
path, base, key, model, ctx = sys.argv[1:]
json.dump({"providers": {"ltw": {"baseUrl": base, "api": "openai-completions", "apiKey": key,
    "models": [{"id": model, "name": model, "reasoning": False, "input": ["text"],
                "contextWindow": int(ctx), "maxTokens": 16384,
                "cost": {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0},
                "compat": {"supportsDeveloperRole": False, "supportsReasoningEffort": False,
                           "maxTokensField": "max_tokens"}}]}}}, open(path, "w"), indent=2)
PY
  pi_rules="Change only these files, with the edit or write tool: ${WRITE[*]}. Do not run anything."
  pi_rules+=" A file to change that is empty or missing: write it whole with the write tool."
  AGENT_CMD=(python3 "$SCRIPT_DIR/pi_run.py" "$OUT" -- env PI_CODING_AGENT_DIR="$OUT/pi-agent"
    PI_WRITE="$(IFS=,; echo "${WRITE[*]}")" PI_MAX_TURNS="$MAX_TURNS"
    pi --mode json --no-session -nc -ns -ne -e "$SCRIPT_DIR/pi_guard.ts"
    --tools read,grep,find,ls,edit,write --provider ltw --model "$MODEL"
    --append-system-prompt "$pi_rules" "@$BRIEF")
  for f in "${WRITE[@]}" ${READ[@]+"${READ[@]}"}; do
    if [ -f "$f" ]; then AGENT_CMD+=("@$f"); fi
  done
  AGENT_CMD+=("Do the task in the first attached file (the brief) now.")
  AGENT_LINE="pi $(pi --version 2> /dev/null | head -1 || true) (tools read, grep, find, ls, edit, write; no bash; at most $MAX_TURNS turns)"
else
  AGENT_CMD=("${AIDER_CMD[@]}" "${args[@]}")
  AGENT_LINE="aider, through $AIDER_ENTRY"
fi

had_cache=$([ -e .aider.tags.cache.v4 ] && echo yes || echo no)
start=$(date +%s)
stage "$AGENT"
# From here on no finding stops the run: every step runs and the report is always written. The
# one exception is an edit outside --write: the watcher below stops aider at once (fail fast).
set +eu
# Unbuffered, so the reply reaches run.log as it streams and `tail -f` shows it live.
# With pi, pi_run.py writes run.log itself; its own output goes to pi-run.txt.
if [ "$AGENT" = pi ]; then agent_log=$OUT/pi-run.txt; else agent_log=$OUT/run.log; fi
PYTHONUNBUFFERED=1 OLLAMA_API_BASE=${OLLAMA_API_BASE:-http://127.0.0.1:11434} \
  perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$TIMEOUT" "${AGENT_CMD[@]}" > "$agent_log" 2>&1 &
aider_pid=$!
stop_agent() { kill -TERM "$aider_pid" 2> /dev/null; sleep 3; kill -KILL "$aider_pid" 2> /dev/null; }
boundary='' LOOP='' tick=0
while kill -0 "$aider_pid" 2> /dev/null; do
  sleep 2
  boundary=$(outside_changes | sort -u)
  if [ -n "$boundary" ]; then stop_agent; break; fi
  # Every 10 s: a reply caught in a loop (one block of lines again and again) never ends by
  # itself; it runs until the window is full, and no edit comes out of it.
  tick=$((tick + 1))
  if [ $((tick % 5)) = 0 ] && [ -f "$OUT/run.log" ]; then
    LOOP=$(python3 "$SCRIPT_DIR/apply_blocks.py" --loop "$OUT/run.log" 2> /dev/null)
    if [ "${LOOP%% *}" = loop ]; then stop_agent; break; fi
    LOOP=''
  fi
done
wait "$aider_pid"
rc=$?
[ -z "$boundary" ] && boundary=$(outside_changes | sort -u)
secs=$(( $(date +%s) - start ))
[ "$had_cache" = no ] && rm -rf .aider.tags.cache.v4
boundary_by=$AGENT

# The reply has edit blocks but no --write file changed: aider dropped them (a second turn after
# adding a file the reply named, or any other cause). Apply them from run.log, to the --write
# files only, before the mechanical fixes.
if [ "$AGENT" = aider ] && [ -z "$boundary" ] && grep -q '^>>>>>>> REPLACE' "$OUT/run.log"; then
  changed=no
  for f in "${WRITE[@]}"; do
    if [ -f "$OUT/before/$f" ]; then cmp -s -- "$OUT/before/$f" "$f" || changed=yes
    elif [ -s "$f" ]; then changed=yes; fi
  done
  if [ $changed = no ]; then
    python3 "$SCRIPT_DIR/apply_blocks.py" "$OUT/run.log" "${WRITE[@]}" > "$OUT/applied-blocks.txt" 2>&1
    why="aider applied none of the reply's edit blocks"
    grep -q 'Add file to the chat?' "$OUT/chat.md" 2> /dev/null &&
      why="$why (it added a file the reply named and sent a second turn)"
    FINDINGS+=("$why; the runner applied what it could from run.log: $(tail -1 "$OUT/applied-blocks.txt") (applied-blocks.txt)")
    boundary=$(outside_changes | sort -u)
  fi
fi
# aider reported SEARCH blocks that did not match and the model's retry turn sent no edit block
# (it said what it would fix and stopped): the failed edits are only in the reply before, often
# written again in full after a block the model broke off. Apply the reply's blocks from run.log;
# apply_blocks.py leaves the ones aider applied (their new text is already in the file).
RETRY_EMPTY=no
if [ "$AGENT" = aider ] && [ -z "$boundary" ] && [ ! -e "$OUT/applied-blocks.txt" ] &&
  [ "$(python3 "$SCRIPT_DIR/apply_blocks.py" --retry-empty "$OUT/run.log" 2> /dev/null)" = yes ]; then
  RETRY_EMPTY=yes
  python3 "$SCRIPT_DIR/apply_blocks.py" "$OUT/run.log" "${WRITE[@]}" > "$OUT/applied-blocks.txt" 2>&1
  FINDINGS+=("aider asked again for the SEARCH block(s) that did not match and the retry turn sent no edit block; the runner applied the reply's blocks from run.log: $(tail -1 "$OUT/applied-blocks.txt") (applied-blocks.txt)")
  boundary=$(outside_changes | sort -u)
fi

# Mechanical fixes (formatting, autofixable lint) before the guard, so it undoes any stray edit.
fix_rc=''
if [ -n "$FIX_CMD" ] && [ -z "$boundary" ]; then
  stage fix
  set +e
  (cd "${TEST_DIR:-$REPO}" && perl -e 'alarm shift; exec @ARGV' 300 sh -c "$FIX_CMD") > "$OUT/fix-output.txt" 2>&1
  fix_rc=$?
  boundary=$(outside_changes | sort -u)
  [ -n "$boundary" ] && boundary_by='--fix-cmd'
fi

# Guard: every path that changed and is not in --write is undone (and kept in OUT/violations).
stage guard
git_status > "$OUT/status-after.txt"
violations=0 restored=''
# A file already dirty before the run goes back to its copy in OUT/dirty-before/ (or is removed
# again when it was a deletion); the model's version is kept in OUT/violations/.
restore_dirty() {
  mkdir -p "$OUT/violations/$(dirname -- "$1")"
  [ -e "$1" ] && cp -p -- "$1" "$OUT/violations/$1"
  if [ -f "$OUT/dirty-before/$1" ]; then
    mkdir -p "$(dirname -- "$1")"; cp -p -- "$OUT/dirty-before/$1" "$1"
  else
    rm -f -- "$1"
  fi
  echo "restored (was already dirty before the run): $1" >> "$OUT/guard.txt"
  restored+="$1"$'\n'
}
while IFS= read -r line; do
  path=${line:3}
  is_allowed "$path" && continue
  violations=$((violations + 1))
  mkdir -p "$OUT/violations/$(dirname -- "$path")"
  if cut -c4- "$OUT/status-before.txt" | grep -qxF -- "$path"; then
    restore_dirty "$path"
  elif [ "${line:0:2}" = '??' ] || [ "${line:0:1}" = A ]; then
    # A new file, or one aider added to the index (it runs git add on a file it creates): out of
    # the index, then moved away.
    [ "${line:0:1}" = A ] && git --literal-pathspecs rm -q --cached -f -- "$path"
    mv -- "$path" "$OUT/violations/$path"
    echo "removed new file: $path" >> "$OUT/guard.txt"
  else
    git --literal-pathspecs diff HEAD -- "$path" > "$OUT/violations/$path.diff"
    git --literal-pathspecs checkout HEAD -- "$path"
    echo "reverted: $path" >> "$OUT/guard.txt"
  fi
done < <(comm -13 "$OUT/status-before.txt" <(sort "$OUT/status-after.txt"))

hash_dirty > "$OUT/dirty-after.sha"
while IFS= read -r line; do
  path=${line:66}
  is_allowed "$path" && continue
  grep -qxF -- "$path" <<< "$restored" && continue
  restore_dirty "$path"
  violations=$((violations + 1))
done < <(comm -23 "$OUT/dirty-before.sha" "$OUT/dirty-after.sha")

# The model's version, after the mechanical fixes: the baseline review_stats.py compares the
# reviewed tests with.
for f in "${WRITE[@]}"; do
  if [ -f "$f" ]; then mkdir -p "$OUT/model/$(dirname -- "$f")"; cp -- "$f" "$OUT/model/$f"; fi
done

# Fail fast: an edit outside --write fails the run. The guard above undid it; the --write files
# go back to how they were (the model's version stays in model/), and nothing else runs.
if [ -n "$boundary" ]; then
  for f in "${WRITE[@]}"; do
    if [ -f "$OUT/before/$f" ]; then cp -- "$OUT/before/$f" "$f"; else rm -f -- "$f"; fi
  done
  stage 'failed: edit outside --write'
  {
    echo "# local-test-writer run: FAILED"
    echo
    echo "$boundary_by edited outside --write; the run was stopped after ${secs}s and the repo put back"
    echo "as it was before the run. Paths (the edits are kept in violations/, the guard's log in"
    echo "guard.txt, the model's test files in model/):"
    echo
    sed 's/^/- /' <<< "$boundary"
    echo
    echo "- model: $MODEL_LINE; $AGENT exit: $rc"
  } > "$OUT/report.md"
  cat "$OUT/report.md"
  echo "out: $OUT"
  exit 3
fi

# Placeholder scan over the added lines of the allowed files, new untracked files included.
: > "$OUT/tests.diff"
for f in "${WRITE[@]}"; do
  [ -f "$f" ] || continue
  base=/dev/null
  [ -f "$OUT/before/$f" ] && base=$OUT/before/$f
  git diff --no-index -- "$base" "$f" >> "$OUT/tests.diff"
done
grep -n -i -E "^\+.*(not implemented|todo|fixme|placeholder${PLACEHOLDER_RE:+|$PLACEHOLDER_RE})" \
  "$OUT/tests.diff" > "$OUT/placeholders.txt" || true
# Without thinking, a model may reason inside the code: comments that talk to themselves, often
# around a half-written test it then writes again under another name.
grep -n -E '^\+\s*(//|#|\*).*\b(Wait,|Actually,|Let me|I need to|Hmm|Re-?doing|I issued|should I)' \
  "$OUT/tests.diff" > "$OUT/thinking-comments.txt" || true
# Invisible characters written as they are (format characters, default-ignorable code points,
# line and paragraph separators): a reader cannot see them, so a test should use an escape.
python3 - "$OUT/tests.diff" > "$OUT/invisible-chars.txt" <<'PY' || true
import sys, unicodedata
IGNORABLE = [(0x00AD, 0x00AD), (0x034F, 0x034F), (0x061C, 0x061C), (0x115F, 0x1160),
             (0x17B4, 0x17B5), (0x180B, 0x180F), (0x200B, 0x200F), (0x202A, 0x202E),
             (0x2060, 0x206F), (0x3164, 0x3164), (0xFE00, 0xFE0F), (0xFEFF, 0xFEFF),
             (0xFFA0, 0xFFA0), (0xFFF0, 0xFFF8), (0x1BCA0, 0x1BCA3), (0x1D173, 0x1D17A),
             (0xE0000, 0xE0FFF)]
def hidden(c):
    o = ord(c)
    return (unicodedata.category(c) in ("Cf", "Zl", "Zp")
            or any(a <= o <= b for a, b in IGNORABLE))
for n, line in enumerate(open(sys.argv[1], encoding="utf-8", errors="replace"), 1):
    if line.startswith("+") and not line.startswith("+++"):
        found = sorted({f"U+{ord(c):04X}" for c in line if hidden(c)})
        if found:
            print(f"{n}: {' '.join(found)}: {line[1:].strip()[:120]}")
PY
added_tests='n/a (no language profile)'
[ -n "$TEST_RE" ] && added_tests=$(grep -c -E "$TEST_RE" "$OUT/tests.diff" || true)
if [ "$COUNT_TESTS" = splitter ]; then
  added_tests=0
  uncounted=''
  for f in "${WRITE[@]}"; do
    [ -f "$OUT/model/$f" ] || continue
    n=$(python3 "$SCRIPT_DIR/review_stats.py" --lang "$TEST_LANG" --count-new "$OUT/before/$f" "$OUT/model/$f" 2>/dev/null)
    case $n in '' | *[!0-9]*) uncounted+=" $f" ;; *) added_tests=$((added_tests + n)) ;; esac
  done
  # A file the splitter could not count: no number rather than a false "no test added".
  [ -n "$uncounted" ] && added_tests="$added_tests, plus n/a for:$uncounted"
fi

test_rc=''
# A RED test fails on a missing module or behaviour; one that does not parse is a broken file:
# the profile's own check (lang_parse_check) on each test file, then PARSE_RE on the test output.
: > "$OUT/parse-errors.txt"
if declare -F lang_parse_check > /dev/null; then
  for f in "${WRITE[@]}"; do [ -f "$f" ] && lang_parse_check "$f" >> "$OUT/parse-errors.txt"; done
fi
if [ -n "$TEST_CMD" ]; then
  stage tests
  set +e
  (cd "${TEST_DIR:-$REPO}" && perl -e 'alarm shift; exec @ARGV' 600 sh -c "$TEST_CMD") > "$OUT/test-output.txt" 2>&1
  test_rc=$?
  [ "$test_rc" = 142 ] && FINDINGS+=("the test command was still running after 600 s (a test hangs?): stopped")
  [ -n "$PARSE_RE" ] && { grep -n -E "$PARSE_RE" "$OUT/test-output.txt" >> "$OUT/parse-errors.txt" || true; }
fi

# Findings: reported, never acted on here.
[ "$rc" = 142 ] && FINDINGS+=("$AGENT stopped by --timeout after ${TIMEOUT}s")
[ -n "$LOOP" ] && { read -r _ n k l <<< "$LOOP"; FINDINGS+=("reply loop: a block of $n lines repeated $k times from line $l of run.log; $AGENT stopped after ${secs}s"); }
[ -z "$LOOP" ] && [ "$rc" != 0 ] && [ "$rc" != 142 ] && FINDINGS+=("$AGENT exited $rc (run.log$([ "$AGENT" = pi ] && echo ', pi-stderr.txt, pi-run.txt'))")
[ -s "$OUT/guard.txt" ] && FINDINGS+=("the guard undid $violations edit(s) outside --write (guard.txt, violations/)")
[ -s "$OUT/parse-errors.txt" ] && FINDINGS+=("a test file does not parse (parse-errors.txt)")
[ -s "$OUT/invisible-chars.txt" ] && FINDINGS+=("$(wc -l < "$OUT/invisible-chars.txt" | tr -d ' ') added line(s) with an invisible character written as it is: write it as an escape (invisible-chars.txt)")
[ -s "$OUT/placeholders.txt" ] && FINDINGS+=("$(wc -l < "$OUT/placeholders.txt" | tr -d ' ') suspected placeholder line(s) (placeholders.txt)")
[ -s "$OUT/thinking-comments.txt" ] && FINDINGS+=("$(wc -l < "$OUT/thinking-comments.txt" | tr -d ' ') line(s) of reasoning left in comments (thinking-comments.txt)")
[ "$added_tests" = 0 ] && FINDINGS+=("no test added")
# With two or more files, a model may write the first and leave another empty or as it was,
# while the total count still looks fine.
if [ ${#WRITE[@]} -gt 1 ] && [ "$added_tests" != 0 ]; then
  for f in "${WRITE[@]}"; do
    if ! grep -q '[^[:space:]]' -- "$f" 2> /dev/null; then
      FINDINGS+=("$f is missing or empty after the run: its tests were not written")
    elif [ -f "$OUT/before/$f" ] && cmp -s -- "$OUT/before/$f" "$f"; then
      FINDINGS+=("$f is unchanged by the run: its tests were not written")
    fi
  done
fi
# A prompt longer than the window: aider warns and still exits 0; an OpenAI-compatible server
# answers 400 (ds4: context_length_exceeded), Ollama cuts the start of the prompt.
over=$(grep -h -o -E 'estimated chat context of [0-9,]+ tokens exceeds the [0-9,]+ token limit|Prompt has [0-9]+ tokens, but the configured context size is [0-9]+' "$OUT/run.log" | head -2 | tr '\n' ';')
[ -n "$over" ] && FINDINGS+=("the prompt is longer than the window: ${over%;} (run.log)")
# A reply cut by the window or the output limit (finish_reason "length"; ds4 stops at the room
# left in its --ctx): aider applies none of its edits, so the test files stay as they were.
grep -q -E 'has hit a token limit!' "$OUT/run.log" &&
  FINDINGS+=("the reply hit the token limit and aider applied none of its edits: $(grep -h -o -E 'Total tokens: ~[0-9,]+ of [0-9,]+' "$OUT/run.log" | head -1) (run.log)")
# An edit block without its closing marker (diff format): aider writes everything up to the next
# block into one file, fences included, and can leave the next file empty. Only the answer is
# counted (apply_blocks.py --count): with thinking on, run.log shows the reasoning first and the
# answer under "**ANSWER**"; aider's report of blocks that failed to match is cut out.
# aider's turns: one line "Tokens: N sent, M received." each. A SEARCH block that does not
# match makes aider ask again; a failure after the last turn's line means a block never applied.
tokens=''
[ "$AGENT" = aider ] && tokens=$(python3 - "$OUT/run.log" <<'PY' 2> /dev/null
import re, sys
rows = re.findall(r"^Tokens: ([\d.]+)([kM]?) sent, ([\d.]+)([kM]?) received",
                  open(sys.argv[1], encoding="utf-8", errors="replace").read(), re.M)
def num(v, u): return float(v) * {"": 1, "k": 1e3, "M": 1e6}[u]
def fmt(x): return f"{x / 1e3:.1f}k" if x >= 1000 else f"{x:.0f}"
if rows:
    sent = sum(num(a, b) for a, b, _, _ in rows); got = sum(num(c, d) for _, _, c, d in rows)
    each = "; ".join(f"{a}{b}/{c}{d}" for a, b, c, d in rows)
    print(f"{fmt(sent)} sent, {fmt(got)} received in {len(rows)} turn(s) ({each})")
PY
)
nomatch=0
[ "$AGENT" = aider ] && nomatch=$(grep -c 'SearchReplaceNoExactMatch' "$OUT/run.log" || true)
if [ "${nomatch:-0}" -gt 0 ]; then
  last_tokens=$(grep -n '^Tokens: ' "$OUT/run.log" | tail -1 | cut -d: -f1)
  last_fail=$(grep -n 'SearchReplaceNoExactMatch' "$OUT/run.log" | tail -1 | cut -d: -f1)
  if [ "${last_fail:-0}" -gt "${last_tokens:-0}" ]; then
    FINDINGS+=("$nomatch SEARCH block(s) did not match the file and the last retry still failed: those edits are missing (run.log, SearchReplaceNoExactMatch)")
  elif [ "$RETRY_EMPTY" = no ]; then
    NOTES+=("$nomatch SEARCH block(s) did not match the file at first; aider asked again and the model fixed them ($(grep -c '^Tokens: ' "$OUT/run.log") turns)")
  fi
fi

# pi: its summary (pi_run.py) instead of aider's log lines.
if [ "$AGENT" = pi ]; then
  pisum() { sed -n "s/^$1=//p" "$OUT/pi-summary.txt" 2> /dev/null; }
  tokens=$(pisum tokens)
  [ "$(pisum turn_limit)" = yes ] && FINDINGS+=("pi stopped at the turn limit (--max-turns $MAX_TURNS): its edits can be incomplete (run.log)")
  case $(pisum stop) in
    error | aborted) FINDINGS+=("pi's last reply ended with $(pisum stop): $(pisum error) (run.log, events.jsonl)") ;;
    length) FINDINGS+=("pi's last reply hit the token limit: its edits can be incomplete (run.log)") ;;
  esac
  # An edit outside --write that pi_guard.ts refused: the same intent that fails an aider run, so
  # a finding, though nothing was changed.
  n=$(pisum blocked); [ "${n:-0}" -gt 0 ] && FINDINGS+=("pi tried $n edit(s) outside --write; pi_guard.ts refused them before they were made (pi-stderr.txt, run.log)")
  n=$(pisum tool_errors); [ "${n:-0}" -gt 0 ] && NOTES+=("$n tool call(s) failed and pi went on (an edit whose old text did not match, a missing file; run.log)")
fi
if [ "$AGENT" = aider ] && [ "$EDIT_FORMAT" = diff ]; then
  read -r n_search n_replace < <(python3 "$SCRIPT_DIR/apply_blocks.py" --count "$OUT/run.log" || echo 0 0)
  [ "$n_search" != "$n_replace" ] &&
    FINDINGS+=("the reply has $n_search SEARCH block(s) but $n_replace '>>>>>>> REPLACE': a block without its end runs on into the next, so aider either wrote that text into a file (a test file can hold the next block's text or stay empty) or found no match (run.log)")
fi
# An existing test the model changed or removed: a finding, unless the brief's "Existing tests
# that change" section names it (then it is listed in the report as briefed).
BRIEFED=()
NOSPLIT=''  # review_stats.py has no test splitter for this language: no change matches the brief
for f in "${WRITE[@]}"; do
  [ -f "$OUT/before/$f" ] || continue
  while IFS= read -r line; do
    case "$line" in
      '') ;;
      'as briefed: '*) BRIEFED+=("$f: ${line#as briefed: }") ;;
      'no test splitter: '*) NOSPLIT=yes ;;
      *) FINDINGS+=("$f: $line") ;;
    esac
  done < <(python3 "$SCRIPT_DIR/review_stats.py" --lang "$TEST_LANG" --existing "$OUT/before/$f" "$OUT/model/$f" "$BRIEF" 2>/dev/null)
done
if [ -n "$fix_rc" ] && [ "$fix_rc" != 0 ]; then
  if [ -n "$FIX_ERROR_RE" ]; then
    expected=${FIX_EXPECTED_RE:-^$}
    [ -n "$RED_LINT_OK" ] && expected="$expected|$(sed 's/[][\\.^$*+?(){}|/]/\\&/g; s/,/|/g' <<< "$RED_LINT_OK")"
    left=$(grep -E "$FIX_ERROR_RE" "$OUT/fix-output.txt" | grep -v -E "$expected" | wc -l | tr -d ' ')
    [ "$left" != 0 ] && FINDINGS+=("$left error(s) left after --fix-cmd, besides the ones RED expects (fix-output.txt)")
  else
    FINDINGS+=("--fix-cmd exited $fix_rc (fix-output.txt)")
  fi
fi

{
  echo "# local-test-writer run"
  echo
  echo "- agent: $AGENT_LINE"
  if [ "$AGENT" = pi ]; then
    echo "- model: $MODEL_LINE; tool calls: $(pisum tool_calls)"
  else
    echo "- model: $MODEL_LINE, edit format $EDIT_FORMAT, repo map tokens $MAP_TOKENS"
  fi
  echo "- $AGENT exit: $rc, time: ${secs}s (timeout ${TIMEOUT}s); tokens: ${tokens:-none reported}"
  [ -n "$fix_rc" ] && echo "- fix command exit: $fix_rc (output in fix-output.txt)"
  echo "- language: $LANG_LABEL"
  echo "- tests added: $added_tests"
  if [ -n "$NOSPLIT" ]; then
    echo "- existing tests changed as the brief asked: n/a (no test splitter for this language: changed lines are counted per file, in Findings)"
  else
    echo "- existing tests changed as the brief asked: ${#BRIEFED[@]}"
    [ ${#BRIEFED[@]} -gt 0 ] && printf '  - %s\n' "${BRIEFED[@]}"
  fi
  echo "- guard: $( [ -s "$OUT/guard.txt" ] && cat "$OUT/guard.txt" | tr '\n' ';' || echo 'no edits outside --write')"
  echo "- suspected placeholders: $(wc -l < "$OUT/placeholders.txt" | tr -d ' ')"
  echo "- reasoning left in comments: $(wc -l < "$OUT/thinking-comments.txt" | tr -d ' ') (thinking-comments.txt)"
  [ -n "$test_rc" ] && echo "- test command exit: $test_rc (output in test-output.txt)"
  [ -s "$OUT/parse-errors.txt" ] && echo "- PARSE ERRORS in a test file: $(wc -l < "$OUT/parse-errors.txt" | tr -d ' ') lines (parse-errors.txt)"
  echo
  echo "- the model's version of each test file: model/<path> (baseline for review_stats.py)"
  echo
  echo "## Findings"
  echo
  if [ ${#FINDINGS[@]} -eq 0 ]; then echo "none"; else printf -- '- %s\n' "${FINDINGS[@]}"; fi
  echo
  echo "## Notes"
  echo
  if [ ${#NOTES[@]} -eq 0 ]; then echo "none"; else printf -- '- %s\n' "${NOTES[@]}"; fi
  echo
  echo "Read tests.diff yourself before trusting any of this: the guard and the scan catch the"
  echo "obvious failures, not a weak assertion."
} > "$OUT/report.md"
cat "$OUT/report.md"
echo "out: $OUT"

exit 0
}
