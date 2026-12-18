#!/usr/bin/env bash
# Stop only what fork.sh started: anvil and the upstream forwarder. Keep artifacts/ and the
# pinned block in run/fork.block.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

stop_pidfile() {
  local file="$1" name="$2" pid
  if [[ ! -f "$file" ]]; then
    echo "cleanup: no $name pidfile"
    return
  fi
  pid="$(tr -d '[:space:]' <"$file")"
  if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
    # fork.sh started it with setsid, so the pid leads its own process group. Signal that group.
    kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
    for _ in $(seq 1 20); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.25
    done
    kill -0 "$pid" 2>/dev/null && { kill -9 -- "-$pid" 2>/dev/null || kill -9 "$pid" 2>/dev/null || true; }
    echo "cleanup: stopped $name pid $pid"
  else
    echo "cleanup: $name pid ${pid:-?} was not running"
  fi
  rm -f "$file"
}

stop_pidfile "$RUN/anvil.pid" anvil
stop_pidfile "$RUN/forwarder.pid" forwarder
rm -f "$FORK_ENV"
echo "cleanup: removed run/fork.env; artifacts kept under $ART"
