#!/usr/bin/env bash
# Start, stop or check the mlx_vlm server the runner talks to with --backend mlx.
#
# Usage: mlx_server.sh up [--model DIR] [--stop-ollama] [--wait SECONDS]
#        mlx_server.sh down [--only-started]
#        mlx_server.sh status
#        mlx_server.sh model
#        mlx_server.sh log
#
# up: starts `mlx_vlm.server --model DIR --host 127.0.0.1 --port PORT --max-tokens 262144
# --enable-thinking --prefill-step-size 512` (DIR: --model, else $MLX_MODEL; up needs one), logs
# to a new file per start, $LOG_DIR/mlx-server-<date>-<time>-<port>.log ($LOG_DIR/current.log
# links to the newest), and waits until /health says that model is loaded (default 300 s).
# Thinking is on for every request and a reply stops at 262144 tokens, thinking included; the
# temperature is per request (the runner sends 1.0). A server already answering with DIR loaded
# is left as it is; one answering with no model and no preload under way (it unloaded its model)
# is asked for DIR once, which loads it. A server answering with another model loaded, or
# loading one, is refused: a request for a model it does not hold makes it unload the one it
# has. Refuses when an Ollama model of 2 GB or more is loaded (unless --stop-ollama, which stops
# each one first), when a ds4-server runs (both do not fit), when an mlx_vlm.server for the port
# runs and does not answer yet, or when another process holds the port. The pid of a server it
# starts goes in $STATE/mlx-server.pid, and it prints `started pid N` once it has started one.
# down: stops the server whose pid `up` recorded, else every mlx_vlm.server for the port (started
# with --port PORT, or with no --port when PORT is 8080, its default), and waits until it
# is gone. --only-started: the recorded one only, never one found by name (the runner's EXIT
# trap: a server it did not start may serve another run).
# status: whether it runs, which model it holds, and the log path.
# Logs stay in $LOG_DIR after the server stops, one file per start: remove old ones by hand.
# model: the folder of the model the server on the port holds; nothing (exit 1) when it holds
# none or does not answer.
# log: the path of the newest log ($LOG_DIR/current.log resolved), whichever skill started the
# server: one server runs at a time (gpu_turn.sh), so the newest is the running one's.
# Memory (a qwen4-35B-A3B MLX 4-bit, 64 GB Mac, 2026-12): 31 GB idle; a 249k-token prompt peaked at 46 GB with
# prefill step 512 (50 GB with the server's 2048), 317 s of prefill. KV cache: 20 KiB per token.
# Environment: MLX_PORT (default 8080), MLX_MODEL, MLX_MAX_TOKENS (default 262144),
# MLX_PREFILL_STEP (the server's --prefill-step-size, default 512; empty: the server's 2048), MLX_LOG_DIR (LOG_DIR, default ~/.mlx-server/logs), OLLAMA_HOST (default 127.0.0.1:11434), LTW_STATE_DIR (default ~/.local/state/<skill>, <skill> being the folder this skill is in).
set -uo pipefail

PORT=${MLX_PORT:-8080} MAX_TOKENS=${MLX_MAX_TOKENS:-262144} PREFILL=${MLX_PREFILL_STEP:-512}
# The state folder is named after the skill folder this file sits in (local-test-writer or
# local-code-writer; the real folder, when the skill is installed as a link), so one file
# serves both skills.
SKILL=$(basename "$(cd "$(dirname "$0")/.." && pwd -P)")
STATE=${LTW_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/$SKILL}
PIDF=$STATE/mlx-server.pid
LOG_DIR=${MLX_LOG_DIR:-$HOME/.mlx-server/logs}
# The newest log; a start makes a new one.
LOG=$(readlink "$LOG_DIR/current.log" 2> /dev/null || true)
case $LOG in '' | /*) ;; *) LOG=$LOG_DIR/$LOG ;; esac
LOG=${LOG:-$LOG_DIR/current.log}
URL=http://127.0.0.1:$PORT

usage() { awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0" >&2; exit 2; }
# health FIELD: one field of /health (python's True/False/None for the rest); exit 1 when the
# port does not answer. -I: no module from the current folder shadows json.
health() {
  local body
  body=$(curl -sf -m 5 "$URL/health" 2> /dev/null) || return 1
  python3 -I -c '
import json, sys
try:
    v = json.loads(sys.argv[2]).get(sys.argv[1])
except Exception:
    sys.exit(1)
print("" if v is None else v)' "$1" "$body"
}
answers() { curl -sf -m 5 "$URL/health" > /dev/null; }
holder() { lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2> /dev/null | awk 'NR > 1 { print $1 " (pid " $2 ")" }' | sort -u; }
is_mlx() { ps -p "$1" -o command= 2> /dev/null | grep -q 'mlx_vlm[.]server'; }
# Pids of the mlx_vlm.server processes for port $1: started with --port $1, or with no --port
# when $1 is 8080, the server's default. A server on another port is not this one.
mlx_pids() {
  ps -axo pid=,command= 2> /dev/null | awk -v port="$1" '/mlx_vlm[.]server/ {
    p = ""
    for (i = 2; i <= NF; i++) { if ($i == "--port") p = $(i + 1); else if ($i ~ /^--port=/) p = substr($i, 8) }
    if (p == port || (p == "" && port == 8080)) print $1 }'
}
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
# Ask the server for MODEL once (one token): it loads a model it does not hold.
ask_load() {
  curl -s -m "$WAIT" -o /dev/null "$URL/v1/chat/completions" -H 'Content-Type: application/json' \
    -d "$(python3 -I -c 'import json, sys; print(json.dumps({"model": sys.argv[1], "max_tokens": 1, "messages": [{"role": "user", "content": "hi"}]}))' "$MODEL")"
}

cmd=${1:-}; [ -n "$cmd" ] || usage; shift
MODEL=${MLX_MODEL:-} STOP_OLLAMA=no WAIT=300 ONLY_STARTED=no
while [ $# -gt 0 ]; do
  case $1 in
    --model) MODEL=$2; shift 2 ;;
    --stop-ollama) STOP_OLLAMA=yes; shift ;;
    --wait) WAIT=$2; shift 2 ;;
    --only-started) ONLY_STARTED=yes; shift ;;
    *) usage ;;
  esac
done
# The server names a model by the folder it was given; one spelling for it: absolute, no ~.
case $MODEL in "~/"*) MODEL=$HOME/${MODEL#"~/"} ;; esac
[ -d "$MODEL" ] && MODEL=$(cd "$MODEL" && pwd)

case $cmd in
  up)
    [ -n "$MODEL" ] || { echo "mlx_server.sh up: no model (pass --model DIR or set MLX_MODEL)" >&2; exit 2; }
    if answers; then
      loaded=$(health loaded_model)
      if [ "$loaded" = "$MODEL" ]; then
        echo "mlx_vlm.server already answering at $URL with $MODEL; left as it is (log: $LOG)"
        exit 0
      fi
      if [ -n "$loaded" ]; then
        echo "mlx_vlm.server at $URL holds $loaded, not $MODEL: stop it first (mlx_server.sh down)" >&2
        exit 1
      fi
      # Answering with no model: still loading the one it was started with, or empty.
      echo "mlx_vlm.server at $URL answers with no model loaded; waiting for its preload" >&2
    elif [ -n "$(mlx_pids "$PORT")" ]; then
      echo "an mlx_vlm.server for port $PORT runs (pid $(mlx_pids "$PORT" | tr '\n' ' ')) and does not answer yet: wait, or stop it (mlx_server.sh down)" >&2
      exit 1
    else
      [ -f "$MODEL/config.json" ] || { echo "no MLX model in $MODEL (no config.json): pass --model or set MLX_MODEL" >&2; exit 1; }
      command -v mlx_vlm.server > /dev/null || { echo "no mlx_vlm.server on PATH (pip install mlx-vlm)" >&2; exit 1; }
      if pgrep -x ds4-server > /dev/null; then
        echo "a ds4-server runs: it and the MLX model do not fit together; stop it first (ds4_server.sh down)" >&2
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
      [ -z "$busy" ] || { echo "port $PORT is held by $busy and does not answer as mlx_vlm.server" >&2; exit 1; }
      mkdir -p "$STATE" "$LOG_DIR" || { echo "cannot make $STATE or $LOG_DIR" >&2; exit 1; }
      LOG=$LOG_DIR/mlx-server-$(date +%Y%m%d-%H%M%S)-$PORT.log
      ln -sfn "$(basename "$LOG")" "$LOG_DIR/current.log"
      # exec, and every stream redirected: no shell is left holding the caller's stdout (a caller
      # in a pipe would wait for the server to stop). $! is then the server's own pid.
      (exec nohup mlx_vlm.server --model "$MODEL" --host 127.0.0.1 --port "$PORT" \
        --max-tokens "$MAX_TOKENS" --enable-thinking ${PREFILL:+--prefill-step-size "$PREFILL"}) > "$LOG" 2>&1 < /dev/null &
      pid=$!
      echo "$pid" > "$PIDF"
      echo "starting mlx_vlm.server ($MODEL, port $PORT, max tokens $MAX_TOKENS, thinking on), log: $LOG"
      echo "started pid $pid"
      started=yes
    fi
    pid=$(cat "$PIDF" 2> /dev/null)
    # A server just started answers /health before its preload begins: never ask it to load.
    asked=no
    [ -n "${started:-}" ] && asked=yes
    for _ in $(seq "$WAIT"); do
      if answers; then
        loaded=$(health loaded_model)
        [ "$loaded" = "$MODEL" ] && [ "$(health model_ready)" = True ] &&
          { echo "ready: $URL/v1 ($MODEL)"; exit 0; }
        if [ -n "$loaded" ] && [ "$loaded" != "$MODEL" ]; then
          echo "mlx_vlm.server at $URL holds $loaded, not $MODEL: stop it first (mlx_server.sh down)" >&2
          exit 1
        fi
        failed=$(health preload_failures)
        [ -z "$failed" ] || [ "$failed" = "{}" ] ||
          { echo "mlx_vlm.server failed to load the model: $failed (log: $LOG)" >&2; exit 1; }
        # No model and no preload under way: it unloaded its model. Asking for MODEL loads it.
        if [ -z "$loaded" ] && [ "$(health preload_in_progress)" != True ] && [ $asked = no ]; then
          echo "mlx_vlm.server holds no model: asking it to load $MODEL" >&2
          asked=yes
          ask_load
          continue
        fi
      fi
      if [ -n "$pid" ] && ! kill -0 "$pid" 2> /dev/null && ! answers; then
        rm -f "$PIDF"; echo "mlx_vlm.server exited; last lines of $LOG:" >&2; tail -n 20 "$LOG" >&2; exit 1
      fi
      sleep 1
    done
    echo "no model ready at $URL after ${WAIT}s; the server is still loading or stuck (log: $LOG)" >&2
    exit 1 ;;
  down)
    pid=$(cat "$PIDF" 2> /dev/null)
    # The recorded pid, while it is still an mlx_vlm.server (a pid number can be reused).
    if [ -n "$pid" ] && is_mlx "$pid"; then
      kill "$pid"
      for _ in $(seq 60); do
        kill -0 "$pid" 2> /dev/null || { rm -f "$PIDF"; echo "mlx_vlm.server stopped (pid $pid)"; exit 0; }
        sleep 1
      done
      echo "mlx_vlm.server still running after 60 s: kill -KILL $pid" >&2
      exit 1
    fi
    rm -f "$PIDF"
    [ "$ONLY_STARTED" = no ] || { echo "no mlx_vlm.server started by mlx_server.sh up in $STATE: none stopped"; exit 0; }
    pids=$(mlx_pids "$PORT")
    [ -n "$pids" ] || { echo "no mlx_vlm.server for port $PORT running"; exit 0; }
    kill $pids
    for _ in $(seq 60); do
      [ -n "$(mlx_pids "$PORT")" ] || { echo "mlx_vlm.server stopped (pid $(echo $pids))"; exit 0; }
      sleep 1
    done
    echo "mlx_vlm.server still running after 60 s: kill -KILL $(echo $pids)" >&2
    exit 1 ;;
  model)
    m=$(health loaded_model) && [ -n "$m" ] && echo "$m" ;;
  log)
    echo "$LOG" ;;
  status)
    pids=$(mlx_pids "$PORT")
    if [ -n "$pids" ]; then ps -p "$(echo $pids | tr ' ' ',')" -o pid=,command=; else echo "no mlx_vlm.server for port $PORT running"; fi
    if answers; then echo "answers: $URL; model: $(health loaded_model)"; else echo "no answer at $URL"; fi
    echo "log: $LOG" ;;
  *) usage ;;
esac
