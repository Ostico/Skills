#!/usr/bin/env bash
# Start, stop or check the Splash server the runner talks to with --backend splash.
#
# Usage: splash_server.sh up [--model-dir PATH] [--draft-model DIR|none] [--stop-ollama] [--wait SECONDS]
#        splash_server.sh down [--only-started]
#        splash_server.sh status
#        splash_server.sh model
#        splash_server.sh name [--model-dir PATH]
#        splash_server.sh check [--model-dir PATH] [--draft-model DIR|none]
#        splash_server.sh log
#
# up: starts `splash serve --model local/NAME --model-dir PATH --draft-model DIR --language-only
# --offline --no-webui --host 127.0.0.1 --port PORT --max-context CTX` and waits until /ready
# answers and /v1/models lists local/NAME (default 300 s). PATH: --model-dir, else
# $SPLASH_MODEL_DIR, else the Muse Glimmer 1.5 30B Q4_K_M GGUF in ~/models/gguf; a GGUF file (the
# first shard of a split one) or a folder holding the model. NAME: $SPLASH_NAME, else the file
# name of PATH in lower case, without .gguf and the -00001-of-0000N shard suffix. DIR, the
# draft model (speculative decoding: the replies are the model's, only faster): --draft-model,
# else $SPLASH_DRAFT, else ~/models/drafts/Muse-Glimmer-1.5-30B-assistant for a Muse Glimmer 1.5
# 30B model or ~/models/drafts/Qwen4-35B-A3B-Dflash2 for a qwen4-35B-A3B model; `none` or no
# draft for another model starts the server without one. Thinking is the model's (on for both);
# the reasoning effort is max on every request (SPLASH_REASONING_EFFORT gives another; `request`
# leaves each request its own); the sampling is per request, Splash's published default for the
# family when a request sets none. Logs go to a new file per start,
# $LOG_DIR/splash-server-<date>-<time>-<port>.log ($LOG_DIR/current.log links to the newest).
# A server already ready with local/NAME is left as it is; one ready with another model is
# refused; one for the port still starting or loading is waited for (and left running, since
# `up` did not start it). Refuses when an Ollama model of 2 GB or more is loaded (unless
# --stop-ollama, which stops each one first), when a ds4-server or an mlx_vlm.server runs (they
# do not fit together), or when another process holds the port. The pid of a server it starts goes in $STATE/splash-server.pid, and it prints
# `started pid N` once it has started one. Missing model or draft files (every shard of a split
# GGUF, the draft's config.json and model.safetensors): exit 2, with the commands that fetch them.
# down: stops the server whose pid `up` recorded (when it serves the port), else every Splash
# server for the port, and
# waits until it is gone (its engine process stops with it). --only-started: the recorded one
# only, never one found by name (the runner's EXIT trap: a server it did not start may serve
# another run).
# status: whether it runs, which model it serves, and the log path.
# model: the id of the model the server on the port serves (local/NAME); nothing (exit 1) when
# it does not answer.
# name: the id `up` would serve for PATH, without starting anything.
# check: exit 0 when the model and draft files `up` would use are there; exit 2 with the
# commands that fetch them otherwise. It starts nothing.
# log: the path of the newest log ($LOG_DIR/current.log resolved).
# Splash keys: the server refuses a thinking.key that is a symbolic link (ELOOP); keep it a
# plain file or a hard link.
# Speed and memory, M5 Pro 64 GB, 2026-12. Muse Glimmer 1.5 30B Q4_K_M with its BF16 assistant
# draft (Splash 1.9.0 or later, effort max): prefill 650 tok/s at 1.4k tokens, 480 at 128k;
# decode 45 to 60 tok/s on code; 19 GB resident, 21 GB at 128k; about 90 s to start (47 s of
# it the Neural Engine calibration). qwen4-35B-A3B abliterated UD-Q4_K_XL with its DFlash2 draft
# (Splash 1.9.1, effort max): prefill 3200 tok/s at 1.4k, 2650 at 380k; decode 110 to 130 tok/s;
# 25 GB resident, 33 GB at 380k; about 10 s to start. On three real tasks, two rounds, Muse wrote
# 54% of qwen4's tokens and took 1.55x as long, but none of its 6 runs broke against 3 of qwen4's.
# Ollama on the qwen4 GGUF: prefill 1090 to 818, decode 57 to 43, 35 to 38 GiB.
# Environment: SPLASH_PORT (default 8001; ds4 owns 8000, Splash's own default), SPLASH_MODEL_DIR,
# SPLASH_DRAFT, SPLASH_NAME (NAME; a leading local/ is kept once), SPLASH_CTX (the window in tokens, default 393216),
# SPLASH_REASONING_EFFORT (default max; `request`: each request's own),
# SPLASH_MAX_CACHE_DISK (Splash's --max-cache-disk; unset: Splash's default, up to 32 GiB of
# SSD), SPLASH_LOG_DIR (LOG_DIR, default ~/.splash-server/logs), OLLAMA_HOST (default
# 127.0.0.1:11434), LTW_STATE_DIR (default ~/.local/state/<skill>, <skill> being the folder
# this skill is in).
set -uo pipefail

# CTX default 393216 (384k): a Claude Code session on this server compacts at 266000 tokens
# (950000 x 28%); the compaction request is that history plus one turn plus a summary of up to
# 32k, so the window needs about 340k. Higher: fewer refusals, more KV memory (about 11 KB per
# token on qwen4, taken only as used). Lower: a session near 262144 can no longer compact.
PORT=${SPLASH_PORT:-8001} CTX=${SPLASH_CTX:-393216}
DEFAULT_MODEL=$HOME/models/gguf/muse-glimmer-1.5-30B-unc/Muse-Glimmer-1.5-30B-Uncensored-Q4_K_M.gguf
MUSE_DRAFT=$HOME/models/drafts/Muse-Glimmer-1.5-30B-assistant
QWEN4_DRAFT=$HOME/models/drafts/Qwen4-35B-A3B-Dflash2
EFFORT=${SPLASH_REASONING_EFFORT:-max}
# The state folder is named after the skill folder this file sits in (local-test-writer or
# local-code-writer; the real folder, when the skill is installed as a link), so one file
# serves both skills.
SKILL=$(basename "$(cd "$(dirname "$0")/.." && pwd -P)")
STATE=${LTW_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/$SKILL}
PIDF=$STATE/splash-server.pid
LOG_DIR=${SPLASH_LOG_DIR:-$HOME/.splash-server/logs}
# The newest log; a start makes a new one.
LOG=$(readlink "$LOG_DIR/current.log" 2> /dev/null || true)
case $LOG in '' | /*) ;; *) LOG=$LOG_DIR/$LOG ;; esac
LOG=${LOG:-$LOG_DIR/current.log}
URL=http://127.0.0.1:$PORT

usage() { awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0" >&2; exit 2; }
case $PORT in '' | *[!0-9]*) echo "SPLASH_PORT: a port number, not '$PORT'" >&2; exit 2 ;; esac
case $CTX in '' | *[!0-9]*) echo "SPLASH_CTX: a whole number of tokens, not '$CTX'" >&2; exit 2 ;; esac
answers() { curl -sf -m 5 "$URL/health" > /dev/null; }
ready() { [ "$(curl -s -o /dev/null -w '%{http_code}' -m 5 "$URL/ready" 2> /dev/null)" = 200 ]; }
# The first model id /v1/models lists (Splash serves one); exit 1 when the port does not answer.
# -I: no module from the current folder shadows json.
served() {
  local body
  body=$(curl -sf -m 5 "$URL/v1/models" 2> /dev/null) || return 1
  python3 -I -c '
import json, sys
try:
    d = json.loads(sys.argv[1]).get("data") or []
    print("".join(c for c in str(d[0].get("id")) if c.isprintable()))
except Exception:
    sys.exit(1)' "$body"
}
holder() { lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2> /dev/null | awk 'NR > 1 { print $1 " (pid " $2 ")" }' | sort -u; }
# A Splash server: its launcher (`.../splash/.../launcher.py serve`, the process `splash serve`
# starts as) or the server it turns into (`.../splash/.../python3 -m server.server`).
is_splash() { ps -p "$1" -o command= 2> /dev/null | grep -Eq 'splash.*(launcher[.]py serve|-m server[.]server)'; }
# Pids of the Splash servers for port $1: started with --port $1, or with no --port when $1 is
# 8000, Splash's default. The engine (`splash serve-native`) is a child of the server and stops
# with it.
splash_pids() {
  ps -axo pid=,command= 2> /dev/null | awk -v port="$1" '/splash/ && /launcher[.]py serve|-m server[.]server/ {
    p = ""
    for (i = 2; i <= NF; i++) { if ($i == "--port") p = $(i + 1); else if ($i ~ /^--port=/) p = substr($i, 8) }
    if (p == port || (p == "" && port == 8000)) print $1 }'
}
mlx_running() { ps -axo command= 2> /dev/null | grep -q 'mlx_vlm[.]server'; }
# Ollama's loaded models of 2 GB or more, one name per line, over HTTP: the ollama CLI opens
# Ollama.app when no server answers.
OLLAMA=${OLLAMA_HOST:-127.0.0.1:11434}
case $OLLAMA in *://*) ;; *) OLLAMA=http://$OLLAMA ;; esac
ollama_big() {
  curl -sf -m 5 "$OLLAMA/api/ps" 2> /dev/null | python3 -I -c '
import json, sys
try:
    for m in json.load(sys.stdin).get("models") or []:
        if isinstance(m.get("size"), (int, float)) and m["size"] >= 2e9:
            print("".join(c for c in str(m.get("name")) if c.isprintable()))
except Exception:
    pass'
}
# The served id for a model path: local/ and the file name in lower case, without .gguf and the
# shard suffix.
name_of() {
  local n
  n=$(basename "$1" | tr '[:upper:]' '[:lower:]')
  n=${n%.gguf}
  n=$(sed -E 's/-[0-9]{5}-of-[0-9]{5}$//' <<< "$n")
  echo "local/$n"
}

# The model and draft files `up` needs; exit 2 with the commands that fetch them.
check_files() {
  local missing=$MODEL base total i f
  [ -e "$MODEL" ] && missing=''
  # A split GGUF: every shard, named like the first.
  case $MODEL in *-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf)
    if [ -z "$missing" ]; then
      base=${MODEL%-?????-of-?????.gguf} total=${MODEL%.gguf}; total=${total##*-of-}
      for i in $(seq 1 $((10#$total))); do
        f=$(printf '%s-%05d-of-%s.gguf' "$base" "$i" "$total")
        [ -f "$f" ] || missing="$missing $f"
      done
    fi ;;
  esac
  if [ -n "$missing" ]; then
    echo "no model at$(printf ' %s' $missing) (give another GGUF file, or set SPLASH_MODEL_DIR). The default one, and qwen4-35B-A3B:" >&2
    d=$(dirname "$DEFAULT_MODEL")
    echo "  hf download AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF $(basename "$DEFAULT_MODEL") --local-dir $d" >&2
    d=$HOME/models/gguf/qwen4-35B-A3B-abl-ud
    echo "  hf download SC117/Qwen4-35B-A3B-abliterated-UD-GGUF --include 'UD-Q4_K_XL/*.gguf' --local-dir $d && mv $d/UD-Q4_K_XL/*.gguf $d/" >&2
    exit 2
  fi
  if [ "$DRAFT" != none ] && { [ ! -f "$DRAFT/config.json" ] || [ ! -f "$DRAFT/model.safetensors" ]; }; then
    echo "no draft model in $DRAFT (give another, or none, or set SPLASH_DRAFT). The Muse Glimmer 1.5 30B one, and the qwen4-35B-A3B one:" >&2
    echo "  hf download meta-models/Muse-Glimmer-1.5-30B-assistant config.json model.safetensors --local-dir $MUSE_DRAFT" >&2
    echo "  mkdir -p $QWEN4_DRAFT && for f in config.json model.safetensors; do curl -fL -o $QWEN4_DRAFT/\$f https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2/resolve/main/\$f; done" >&2
    exit 2
  fi
}

cmd=${1:-}; [ -n "$cmd" ] || usage; shift
MODEL=${SPLASH_MODEL_DIR:-$DEFAULT_MODEL} DRAFT=${SPLASH_DRAFT:-} STOP_OLLAMA=no WAIT=300 ONLY_STARTED=no
while [ $# -gt 0 ]; do
  case $1 in
    --model-dir) [ $# -ge 2 ] || usage; MODEL=$2; shift 2 ;;
    --draft-model) [ $# -ge 2 ] || usage; DRAFT=$2; shift 2 ;;
    --stop-ollama) STOP_OLLAMA=yes; shift ;;
    --wait) [ $# -ge 2 ] || usage; WAIT=$2; shift 2 ;;
    --only-started) ONLY_STARTED=yes; shift ;;
    *) usage ;;
  esac
done
case $WAIT in '' | *[!0-9]*) echo "--wait: a whole number of seconds, not '$WAIT'" >&2; exit 2 ;; esac
# One spelling for the paths: absolute, no ~.
case $MODEL in "~/"*) MODEL=$HOME/${MODEL#"~/"} ;; esac
case $DRAFT in "~/"*) DRAFT=$HOME/${DRAFT#"~/"} ;; esac
if [ -d "$MODEL" ]; then MODEL=$(cd "$MODEL" && pwd)
elif [ -f "$MODEL" ]; then MODEL=$(cd "$(dirname "$MODEL")" && pwd)/$(basename "$MODEL"); fi
if [ -n "${SPLASH_NAME:-}" ]; then NAME=local/${SPLASH_NAME#local/}; else NAME=$(name_of "$MODEL"); fi
# Each draft serves its own model only (the dflash-*.gguf drafters of Muse are not supported);
# another model gets none unless given one.
if [ -z "$DRAFT" ]; then
  case $NAME in
    *muse-glimmer-1.5-30b*) DRAFT=$MUSE_DRAFT ;;
    *qwen4-35b-a3b*) DRAFT=$QWEN4_DRAFT ;;
    *) DRAFT=none ;;
  esac
fi
[ "$DRAFT" = none ] || [ ! -d "$DRAFT" ] || DRAFT=$(cd "$DRAFT" && pwd)

case $cmd in
  up)
    pid=''
    if answers && ready; then
      have=$(served)
      if [ "$have" = "$NAME" ]; then
        echo "Splash already answering at $URL with $NAME; left as it is (log: $LOG)"
        # Its effort is the one it started with: say so when it is not the one asked for.
        eff=$(curl -sf -m 5 "$URL/status" 2> /dev/null | python3 -I -c '
import json, sys
try:
    print("".join(c for c in str(json.load(sys.stdin).get("reasoning_effort") or "request") if c.isprintable()))
except Exception:
    pass')
        [ -z "$eff" ] || [ "$eff" = "$EFFORT" ] ||
          echo "note: it runs at reasoning effort $eff, not $EFFORT (stop it first to change that)" >&2
        exit 0
      fi
      echo "Splash at $URL serves ${have:-an unknown model}, not $NAME: stop it first (splash_server.sh down)" >&2
      exit 1
    elif answers || [ -n "$(splash_pids "$PORT")" ]; then
      # Another start under way (its model loading): wait for it, as for one started here.
      echo "a Splash server for port $PORT runs and is not ready yet: waiting for it" >&2
    else
      check_files
      command -v splash > /dev/null || { echo "no splash on PATH (brew install incoai/tap/splash)" >&2; exit 1; }
      if pgrep -x ds4-server > /dev/null; then
        echo "a ds4-server runs: it and the Splash model do not fit together; stop it first (ds4_server.sh down)" >&2
        exit 1
      fi
      if mlx_running; then
        echo "an mlx_vlm.server runs: it and the Splash model do not fit together; stop it first (mlx_server.sh down)" >&2
        exit 1
      fi
      # Only models of 2 GB or more count: a small embedding model fits beside it.
      big=$(ollama_big)
      if [ -n "$big" ]; then
        if [ "$STOP_OLLAMA" = yes ]; then
          for m in $big; do ollama stop "$m" && echo "stopped Ollama model $m"; done
        else
          echo "Ollama has loaded: $(echo $big); stop it first (ollama stop <model>) or pass --stop-ollama" >&2
          exit 1
        fi
      fi
      busy=$(holder)
      [ -z "$busy" ] || { echo "port $PORT is held by $busy and does not answer as Splash" >&2; exit 1; }
      mkdir -p "$STATE" "$LOG_DIR" || { echo "cannot make $STATE or $LOG_DIR" >&2; exit 1; }
      LOG=$LOG_DIR/splash-server-$(date +%Y%m%d-%H%M%S)-$PORT.log
      ln -sfn "$(basename "$LOG")" "$LOG_DIR/current.log"
      args=(--model "$NAME" --model-dir "$MODEL" --language-only --offline --no-webui
        --host 127.0.0.1 --port "$PORT" --max-context "$CTX")
      [ "$DRAFT" = none ] || args+=(--draft-model "$DRAFT")
      # The flag wins over the variable; `request` drops both, so each request keeps its own.
      if [ "$EFFORT" = request ]; then unset SPLASH_REASONING_EFFORT; else args+=(--reasoning-effort "$EFFORT"); fi
      [ -z "${SPLASH_MAX_CACHE_DISK:-}" ] || args+=(--max-cache-disk "$SPLASH_MAX_CACHE_DISK")
      # exec, and every stream redirected: no shell is left holding the caller's stdout (a caller
      # in a pipe would wait for the server to stop). $! is then the server's own pid (the
      # launcher, which turns into the server under the same pid).
      (exec nohup splash serve "${args[@]}") > "$LOG" 2>&1 < /dev/null &
      pid=$!
      echo "$pid" > "$PIDF"
      echo "starting Splash ($NAME from $MODEL, draft $DRAFT, port $PORT, window $CTX, effort $EFFORT), log: $LOG"
      echo "started pid $pid"
    fi
    for _ in $(seq "$WAIT"); do
      if ready; then
        have=$(served)
        [ "$have" = "$NAME" ] && { echo "ready: $URL/v1 ($NAME)"; exit 0; }
        [ -z "$have" ] || { echo "Splash at $URL serves $have, not $NAME (log: $LOG)" >&2; exit 1; }
      fi
      if [ -n "$pid" ]; then
        kill -0 "$pid" 2> /dev/null ||
          { rm -f "$PIDF"; echo "Splash exited; last lines of $LOG:" >&2; tail -n 20 "$LOG" >&2; exit 1; }
      elif ! answers && [ -z "$(splash_pids "$PORT")" ]; then
        echo "the Splash server for port $PORT exited (log: $LOG)" >&2; exit 1
      fi
      sleep 1
    done
    echo "Splash not ready at $URL after ${WAIT}s; it is still loading or stuck (log: $LOG)" >&2
    exit 1 ;;
  down)
    pid=$(cat "$PIDF" 2> /dev/null)
    # The recorded pid, while it is still a Splash server for the port (a pid number can be
    # reused, and another port's server may have written the file).
    if [ -n "$pid" ] && is_splash "$pid" && splash_pids "$PORT" | grep -qx "$pid"; then
      kill "$pid"
      for _ in $(seq 60); do
        kill -0 "$pid" 2> /dev/null || { rm -f "$PIDF"; echo "Splash stopped (pid $pid)"; exit 0; }
        sleep 1
      done
      echo "Splash still running after 60 s: kill -KILL $pid" >&2
      exit 1
    fi
    rm -f "$PIDF"
    [ "$ONLY_STARTED" = no ] || { echo "no Splash server started by splash_server.sh up in $STATE: none stopped"; exit 0; }
    pids=$(splash_pids "$PORT")
    [ -n "$pids" ] || { echo "no Splash server for port $PORT running"; exit 0; }
    kill $pids
    for _ in $(seq 60); do
      [ -n "$(splash_pids "$PORT")" ] || { echo "Splash stopped (pid $(echo $pids))"; exit 0; }
      sleep 1
    done
    echo "Splash still running after 60 s: kill -KILL $(echo $pids)" >&2
    exit 1 ;;
  model)
    m=$(served) && [ -n "$m" ] && echo "$m" ;;
  name)
    echo "$NAME" ;;
  check)
    check_files ;;
  log)
    echo "$LOG" ;;
  status)
    pids=$(splash_pids "$PORT")
    if [ -n "$pids" ]; then ps -p "$(echo $pids | tr ' ' ',')" -o pid=,command= | cut -c1-200; else echo "no Splash server for port $PORT running"; fi
    if answers; then echo "answers: $URL; model: $(served); ready: $(ready && echo yes || echo no)"; else echo "no answer at $URL"; fi
    echo "log: $LOG" ;;
  *) usage ;;
esac
