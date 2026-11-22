#!/usr/bin/env bash
# Follow a run of local-test-writer or local-code-writer while it works: the step under way, the
# model's reply as it streams (run.log), and report.md once the run ends. Ctrl-C stops
# following, not the run.
#
# Usage:
#   follow_run.sh            follow the run that holds the GPU, else the latest run of either skill
#   follow_run.sh OUT-DIR    follow that run
#   follow_run.sh --list     the last runs of both skills, one start and one end line each
#   follow_run.sh --path     the full path of the latest run's log (run.log)
#
# Each skill's runner writes its runs under its own state folder,
# ${XDG_STATE_HOME:-~/.local/state}/local-test-writer or .../local-code-writer, with a link
# `current` to its latest run; the latest run is the one started last. Runs wait in a queue for
# the GPU (gpu_turn.sh, $LMW_GPU_QUEUE): while one holds it, that run is the one followed, and the
# runs waiting behind it are listed first. With LTW_STATE_DIR set, only that folder is read. One short command serves both skills (the two copies of this file
# are the same), installed by install_lmw_log.sh next to this file:
#   bash ~/.claude/skills/<skill>/scripts/install_lmw_log.sh
set -euo pipefail

# The whole body is one { ...; } group: bash reads it before running any of it, so a new copy
# of this file (sync_shared.sh) cannot break a follow under way.
{
if [ -n "${LTW_STATE_DIR:-}" ]; then
  STATES=("$LTW_STATE_DIR")
else
  base=${XDG_STATE_HOME:-$HOME/.local/state}
  STATES=("$base/local-test-writer" "$base/local-code-writer")
fi
# The runner pids in the GPU queue, first the one that holds the GPU (gpu_turn.sh pids).
# lmw-log is a link to this file: follow it to the folder that holds gpu_turn.sh.
self=$0
while [ -L "$self" ]; do
  l=$(readlink "$self"); case $l in /*) self=$l ;; *) self=$(dirname -- "$self")/$l ;; esac
done
QUEUED=$(bash "$(dirname -- "$self")/gpu_turn.sh" pids 2> /dev/null)
# The run folder of a runner pid: the last start line of that pid in runs.tsv whose folder still
# names that pid.
run_of() {
  local s o
  for s in "${STATES[@]}"; do
    [ -f "$s/runs.tsv" ] || continue
    o=$(awk -F '\t' -v p="$1" '$2 == "start" && $3 == p { o = $6 } END { print o }' "$s/runs.tsv")
    [ -n "$o" ] && [ "$(cat "$o/pid" 2> /dev/null)" = "$1" ] && { echo "$o"; return 0; }
  done
  return 1
}
# The run to follow: the first queued run with a run folder (it holds the GPU, or is next), else
# of each folder's `current`, the one whose pid file (written at the start) is newest.
latest() {
  local s best='' p
  for p in $QUEUED; do run_of "$p" && return 0; done
  for s in "${STATES[@]}"; do
    [ -e "$s/current" ] || continue
    if [ -z "$best" ] || [ "$s/current/pid" -nt "$best/pid" ]; then best=$s/current; fi
  done
  [ -n "$best" ] && echo "$best"
}
case ${1:-} in
  -h|--help) awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0" >&2; exit 2 ;;
  --list)
    runs=$(for s in "${STATES[@]}"; do
      if [ -f "$s/runs.tsv" ]; then sed "s|^|$(basename "$s")	|" "$s/runs.tsv"; fi
    done | sort -t '	' -k 2,2 -s | tail -n 20)
    if [ -n "$runs" ]; then echo "$runs"; else echo "no runs in ${STATES[*]}"; fi
    exit 0 ;;
  --path)
    cur=$(latest) || { echo "no run yet in ${STATES[*]}" >&2; exit 2; }
    echo "$(cd "$cur" && pwd -P)/run.log"; exit 0 ;;
esac
OUT=${1:-$(latest || true)}
[ -n "$OUT" ] && [ -d "$OUT" ] || { echo "no run at ${OUT:-${STATES[*]}}" >&2; exit 2; }
OUT=$(cd "$OUT" && pwd -P)

stage() { cat "$OUT/stage" 2>/dev/null || echo unknown; }
# Running: the pid is alive and the stage is not "done" (a reused pid of a dead run is not).
running() {
  local pid
  pid=$(cat "$OUT/pid" 2>/dev/null) || return 1
  kill -0 "$pid" 2>/dev/null && [[ $(stage) != done* && $(stage) != failed* && $(stage) != stopped* ]]
}

echo "run: $OUT"
# The other runs in the GPU queue, so a run that only waits is no mystery.
n=0
for p in $QUEUED; do
  n=$((n + 1))
  [ "$p" != "$(cat "$OUT/pid" 2> /dev/null)" ] || continue
  if [ $n = 1 ]; then what='has the GPU'; else what='waiting'; fi
  echo "queue: $what: pid $p $(run_of "$p" || echo '(no run folder)')"
done
if ! running; then
  echo "not running; stage: $(stage)"
  [ -f "$OUT/report.md" ] && cat "$OUT/report.md"
  exit 0
fi
ollama ps 2>/dev/null | sed 1d || true

touch "$OUT/run.log"
tail -n +1 -F "$OUT/run.log" 2>/dev/null &
tailpid=$!
trap 'kill $tailpid 2>/dev/null || true' EXIT

last=''
while running; do
  now=$(stage)
  if [ "$now" != "$last" ]; then
    printf '\n== stage: %s (%s)\n' "$now" "$(date +%T)"
    last=$now
  fi
  sleep 2
done
sleep 1
printf '\n== %s (%s)\n' "$(stage)" "$(date +%T)"
[ -f "$OUT/report.md" ] && cat "$OUT/report.md"
exit 0
}
