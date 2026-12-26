#!/usr/bin/env bash
# Wait for a run's turn on the GPU: runs of local-test-writer and local-code-writer queue for it
# and start on their own, with no one to ask.
#
# Usage: gpu_turn.sh take --for mlx|ds4|ollama|splash [--api-base URL] --pid PID [--stage FILE] [--poll SECONDS]
#        gpu_turn.sh release --pid PID
#        gpu_turn.sh status
#        gpu_turn.sh pids
#
# The GPU fits one large model: an Ollama model of 2 GB or more (about 35 to 38 GiB with
# qwen4-35B-A3B), an mlx_vlm server, a ds4 server (about 48 GiB) or a Splash server (about 19 to
# 21 GB with Muse Glimmer 1.5 30B, 25 to 33 GB with qwen4-35B-A3B).
# take: queue the run, wait for its turn, wait until the GPU is free, and exit 0.
#   Queue: one ticket per run in $QUEUE, named by its arrival time and PID (the runner's pid).
#   The oldest ticket whose runner still lives has the turn. It stays until release, so the run
#   holds the GPU until its runner ends; a ticket whose runner is gone is dropped. A ticket lost
#   while its runner lives is written again under the same name, so the run keeps its place.
#   When the runner itself dies, take exits 1.
#   At its turn the run waits while:
#   - a ds4-server runs and its port does not answer (it is starting, busy or stuck);
#   - a client holds a connection to the ds4 port (a request is running);
#   - an mlx_vlm.server for the mlx port runs and the port does not answer, is still loading its model, or a
#     client holds a connection to it;
#   - a Splash server for the Splash port runs and the port does not answer, is not ready yet
#     (loading its model), or a client holds a connection to it;
#   - with --for mlx, ds4 or splash: Ollama holds a model of 2 GB or more. Ollama unloads a model by itself
#     after its keep-alive (5 minutes by default). Ollama's open connections tell nothing: a
#     client such as an embedding daemon keeps them open while idle. An Ollama that does not
#     answer counts as holding nothing.
#   With --for ollama, Ollama itself queues the requests and swaps an idle model out.
#   --api-base: the server's URL (OPENAI_API_BASE); its port is the ds4 port with --for ds4 (8000
#   when it names none), the mlx port with --for mlx (8080 when it names none), the Splash port
#   with --for splash (8001 when it names none). A host other than 127.0.0.1 or localhost has its own GPU: take prints a note
#   and exits 0 at once, with no ticket.
#   The GPU is free when two checks, POLL seconds apart (default 10), find none of these. Then,
#   it stops an idle server of another kind, which never gives the GPU back by itself: an idle
#   ds4-server (ds4_server.sh down) with --for mlx, ollama or splash, an idle mlx_vlm.server
#   (mlx_server.sh down) with --for ds4, ollama or splash, an idle Splash server
#   (splash_server.sh down) with --for ds4, mlx or ollama.
#   Each new reason to wait goes to stderr and, with --stage, into FILE.
# release: drop PID's ticket (the runner's EXIT trap does it).
# status: the queue (live tickets only) and what holds the GPU now. Exit 0 free, 1 busy; it
#   changes nothing.
# pids: the runner pids of the live tickets, oldest first (the first holds the GPU); it changes
#   nothing.
# Exit: 0 turn taken (take) or done; 1 the runner is gone or the ticket cannot be written;
#   2 bad arguments.
# Environment: DS4_PORT (default 8000), MLX_PORT (default 8080), SPLASH_PORT (default 8001), OLLAMA_HOST (default 127.0.0.1:11434),
# LMW_GPU_QUEUE (default ~/.local/state/local-writer-gpu; one folder for both skills),
# LMW_GPU_POLL (the default of --poll).
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname -- "$0")" && pwd -P)
QUEUE=${LMW_GPU_QUEUE:-${XDG_STATE_HOME:-$HOME/.local/state}/local-writer-gpu}
DS4_PORT=${DS4_PORT:-8000} MLX_PORT=${MLX_PORT:-8080} SPLASH_PORT=${SPLASH_PORT:-8001}
OLLAMA=${OLLAMA_HOST:-127.0.0.1:11434}
case $OLLAMA in *://*) ;; *) OLLAMA=http://$OLLAMA ;; esac

usage() { awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0" >&2; exit 2; }

cmd=${1:-}; [ -n "$cmd" ] || usage; shift
FOR='' PID='' STAGE='' POLL=${LMW_GPU_POLL:-10} API_BASE='' HOST='' API_PORT=''
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case $1 in
    --for) FOR=$2 ;;
    --pid) PID=$2 ;;
    --stage) STAGE=$2 ;;
    --poll) POLL=$2 ;;
    --api-base)
      API_BASE=$2 HOST=${2#*://}; HOST=${HOST%%/*}
      port=${HOST#*:}; [ "$port" != "$HOST" ] && API_PORT=$port || API_PORT=default
      HOST=${HOST%%:*} ;;
    *) usage ;;
  esac
  shift 2
done
# --api-base names the port of the server --for picks (it may come before --for).
case $API_PORT:$FOR in
  '':*) ;;
  default:mlx) MLX_PORT=8080 ;;
  default:splash) SPLASH_PORT=8001 ;;
  default:*) DS4_PORT=8000 ;;
  *:mlx) MLX_PORT=$API_PORT ;;
  *:splash) SPLASH_PORT=$API_PORT ;;
  *) DS4_PORT=$API_PORT ;;
esac
case $POLL in '' | *[!0-9]*) echo "--poll: a whole number of seconds, not '$POLL'" >&2; exit 2 ;; esac
case $PID in *[!0-9]*) echo "--pid: a process id, not '$PID'" >&2; exit 2 ;; esac
case $DS4_PORT in '' | *[!0-9]*) echo "DS4_PORT: a port number, not '$DS4_PORT'" >&2; exit 2 ;; esac
case $MLX_PORT in '' | *[!0-9]*) echo "MLX_PORT: a port number, not '$MLX_PORT'" >&2; exit 2 ;; esac
case $SPLASH_PORT in '' | *[!0-9]*) echo "SPLASH_PORT: a port number, not '$SPLASH_PORT'" >&2; exit 2 ;; esac

# A ticket holds its runner's start time: a pid number can be reused by another process. ps
# prints that time in the caller's language and time zone, so every caller reads it in the same
# ones; otherwise a call from another shell would take a live ticket for a dead one.
started() { LC_ALL=C TZ=UTC0 ps -p "$1" -o lstart= 2> /dev/null; }
alive() {  # ticket file
  local s
  s=$(started "${1##*-}")
  [ -n "$s" ] && [ "$s" = "$(cat "$1" 2> /dev/null)" ]
}
# Live tickets, oldest first. With "drop", dead ones are removed on the way.
tickets() {
  local t
  for t in "$QUEUE"/*-*; do
    [ -f "$t" ] || continue
    if alive "$t"; then echo "$t"; elif [ "${1:-}" = drop ]; then rm -f "$t"; fi
  done | LC_ALL=C sort
}
# Write a ticket whole: a concurrent check never sees it empty and takes it for a dead one.
write_ticket() {
  local tmp=$QUEUE/.new.$PID
  started "$PID" > "$tmp" 2> /dev/null && [ -s "$tmp" ] && mv -f "$tmp" "$1" ||
    { rm -f "$tmp"; echo "gpu_turn.sh: cannot write the ticket $1" >&2; exit 1; }
}

# Pids of the mlx_vlm.server processes for MLX_PORT: started with --port MLX_PORT, or with no
# --port when MLX_PORT is 8080, the server's default (as in mlx_server.sh).
mlx_pids() {
  ps -axo pid=,command= 2> /dev/null | awk -v port="$MLX_PORT" '/mlx_vlm[.]server/ {
    p = ""
    for (i = 2; i <= NF; i++) { if ($i == "--port") p = $(i + 1); else if ($i ~ /^--port=/) p = substr($i, 8) }
    if (p == port || (p == "" && port == 8080)) print $1 }'
}
# Pids of the Splash servers for SPLASH_PORT (as in splash_server.sh): the launcher or the server
# it turns into, started with --port SPLASH_PORT, or with no --port when SPLASH_PORT is 8000.
splash_pids() {
  ps -axo pid=,command= 2> /dev/null | awk -v port="$SPLASH_PORT" '/splash/ && /launcher[.]py serve|-m server[.]server/ {
    p = ""
    for (i = 2; i <= NF; i++) { if ($i == "--port") p = $(i + 1); else if ($i ~ /^--port=/) p = substr($i, 8) }
    if (p == port || (p == "" && port == 8000)) print $1 }'
}
# Why the GPU is not free now, one reason per line; nothing when it is free.
ds4_answers() { curl -sf -m 5 "http://127.0.0.1:$DS4_PORT/v1/models" > /dev/null; }
busy() {
  if pgrep -x ds4-server > /dev/null; then
    if ! ds4_answers; then
      echo "ds4-server runs and port $DS4_PORT does not answer (starting, busy or stuck)"
    else
      # Connections to the local ds4 port only; the server's own end of each is left out.
      local clients
      clients=$(lsof -nP -iTCP@127.0.0.1:"$DS4_PORT" -sTCP:ESTABLISHED 2> /dev/null |
        awk 'NR > 1 && $1 !~ /^ds4/ { print $1 " (pid " $2 ")" }' | sort -u | tr '\n' ' ')
      [ -z "$clients" ] || echo "ds4 is answering a request of ${clients% }"
    fi
  fi
  local mlx_pids
  mlx_pids=$(mlx_pids | tr '\n' ' ')
  if [ -n "$mlx_pids" ]; then
    local h
    if ! h=$(curl -sf -m 5 "http://127.0.0.1:$MLX_PORT/health" 2> /dev/null); then
      echo "mlx_vlm.server runs and port $MLX_PORT does not answer (starting, busy or stuck)"
    elif python3 -I -c 'import json, sys; sys.exit(0 if json.loads(sys.argv[1]).get("preload_in_progress") else 1)' "$h" 2> /dev/null; then
      echo "mlx_vlm.server is loading its model"
    else
      # Connections to the local mlx port only; the server's own end of each is left out.
      local clients
      clients=$(lsof -nP -iTCP@127.0.0.1:"$MLX_PORT" -sTCP:ESTABLISHED 2> /dev/null |
        awk -v own=" $mlx_pids" 'NR > 1 && index(own, " " $2 " ") == 0 { print $1 " (pid " $2 ")" }' | sort -u | tr '\n' ' ')
      [ -z "$clients" ] || echo "mlx_vlm.server is answering a request of ${clients% }"
    fi
  fi
  local splash_pids
  splash_pids=$(splash_pids | tr '\n' ' ')
  if [ -n "$splash_pids" ]; then
    if ! curl -sf -m 5 "http://127.0.0.1:$SPLASH_PORT/health" > /dev/null 2>&1; then
      echo "Splash runs and port $SPLASH_PORT does not answer (starting, busy or stuck)"
    elif [ "$(curl -s -o /dev/null -w '%{http_code}' -m 5 "http://127.0.0.1:$SPLASH_PORT/ready" 2> /dev/null)" != 200 ]; then
      echo "Splash is loading its model"
    else
      # Connections to the local Splash port only; the server's own end of each is left out.
      local clients
      clients=$(lsof -nP -iTCP@127.0.0.1:"$SPLASH_PORT" -sTCP:ESTABLISHED 2> /dev/null |
        awk -v own=" $splash_pids" 'NR > 1 && index(own, " " $2 " ") == 0 { print $1 " (pid " $2 ")" }' | sort -u | tr '\n' ' ')
      [ -z "$clients" ] || echo "Splash is answering a request of ${clients% }"
    fi
  fi
  if [ "$FOR" != ollama ]; then
    # -I: no module from the current folder (the repo under work) shadows json.
    curl -sf -m 5 "$OLLAMA/api/ps" 2> /dev/null | python3 -I -c '
import json, sys
try:
    for m in json.load(sys.stdin).get("models") or []:
        size = m.get("size")
        if isinstance(size, (int, float)) and size >= 2e9:
            name = "".join(c for c in str(m.get("name")) if c.isprintable())
            print("Ollama holds %s (%.0f GB) until %s" % (name, size / 1e9, m.get("expires_at", "?")))
except Exception:
    pass
'
  fi
}
say_stage() { [ -z "$STAGE" ] || { printf '%s\n' "$1" > "$STAGE"; } 2> /dev/null || true; }

case $cmd in
  take)
    case $FOR in mlx | ds4 | ollama | splash) ;; *) echo "take: --for mlx, ds4, ollama or splash" >&2; exit 2 ;; esac
    if [ -n "$API_BASE" ]; then
      case $HOST in
        127.0.0.1 | localhost) ;;
        *) echo "note: the server at $API_BASE is not on this machine: no GPU turn taken here" >&2; exit 0 ;;
      esac
    fi
    [ -n "$PID" ] && [ -n "$(started "$PID")" ] || { echo "take: --pid of a running process" >&2; exit 2; }
    mkdir -p "$QUEUE" || { echo "gpu_turn.sh: cannot make the queue folder $QUEUE" >&2; exit 1; }
    # This runner's live ticket (take run twice), else a new one; a stale ticket of the same pid
    # number (a dead runner's) is dropped.
    t=''
    for f in "$QUEUE"/*-"$PID"; do
      [ -f "$f" ] || continue
      if [ -z "$t" ] && alive "$f"; then t=$f; else rm -f "$f"; fi
    done
    [ -n "$t" ] || { t=$QUEUE/$(date +%s)-$PID; write_ticket "$t"; }
    said='' free=0
    while :; do
      [ -n "$(started "$PID")" ] || { echo "gpu_turn.sh: the runner (pid $PID) is gone" >&2; exit 1; }
      [ -f "$t" ] || write_ticket "$t"
      list=$(tickets drop)
      head=$(head -1 <<< "$list")
      if [ "$head" != "$t" ]; then
        ahead=$(awk -v t="$t" '$0 == t { exit } { n++; sub(/.*-/, ""); p = p " " $0 } END { print n " run(s) ahead, pid" p }' <<< "$list")
        why=("waiting for the GPU: $ahead")
        free=0
      else
        reasons=$(busy)
        if [ -z "$reasons" ]; then
          free=$((free + 1))
          [ "$free" -ge 2 ] && break
          why=("checking the GPU once more")
        else
          free=0
          why=()
          while IFS= read -r r; do why+=("waiting for the GPU: $r"); done <<< "$reasons"
        fi
      fi
      now=$(printf '%s\n' "${why[@]}")
      if [ "$now" != "$said" ]; then
        printf '%s\n' "${why[@]}" >&2
        say_stage "${why[0]}"
        said=$now
      fi
      sleep "$POLL"
    done
    if [ "$FOR" != ds4 ] && pgrep -x ds4-server > /dev/null; then
      echo "ds4-server is idle: stopping it, $FOR needs the memory" >&2
      say_stage "stopping the idle ds4-server"
      bash "$SCRIPT_DIR/ds4_server.sh" down >&2 || exit 1
    fi
    if [ "$FOR" != mlx ] && [ -n "$(mlx_pids)" ]; then
      echo "mlx_vlm.server is idle: stopping it, $FOR needs the memory" >&2
      say_stage "stopping the idle mlx_vlm.server"
      MLX_PORT=$MLX_PORT bash "$SCRIPT_DIR/mlx_server.sh" down >&2 || exit 1
    fi
    if [ "$FOR" != splash ] && [ -n "$(splash_pids)" ]; then
      echo "Splash is idle: stopping it, $FOR needs the memory" >&2
      say_stage "stopping the idle Splash server"
      SPLASH_PORT=$SPLASH_PORT bash "$SCRIPT_DIR/splash_server.sh" down >&2 || exit 1
    fi
    say_stage "GPU turn taken"
    echo "GPU turn taken (pid $PID)" >&2
    exit 0 ;;
  release)
    [ -n "$PID" ] || usage
    rm -f "$QUEUE"/*-"$PID"
    exit 0 ;;
  status)
    list=$(tickets)
    if [ -n "$list" ]; then
      echo "queue (oldest first; the first has the GPU):"
      while IFS= read -r t; do
        p=${t##*-} s=${t##*/}; s=${s%%-*}
        when=$(/bin/date -r "$s" '+%F %T' 2> /dev/null || date -d "@$s" '+%F %T' 2> /dev/null || echo "$s")
        echo "  pid $p since $when: $(ps -p "$p" -o command= | cut -c1-100)"
      done <<< "$list"
    else
      echo "queue: empty"
    fi
    reasons=$(busy)
    if [ -z "$reasons" ] && [ -z "$list" ]; then echo "GPU: free"; exit 0; fi
    [ -z "$reasons" ] || printf '%s\n' "$reasons"
    exit 1 ;;
  pids)
    tickets | sed 's/.*-//'
    exit 0 ;;
  *) usage ;;
esac
