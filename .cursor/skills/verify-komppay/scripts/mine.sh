#!/usr/bin/env bash
# mine.sh <n>: mine n empty blocks, for confirmation counts. Prints the new head.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[[ $# -eq 1 && "$1" =~ ^[0-9]+$ && "$1" -gt 0 ]] || die "usage: mine.sh <n>"
load_fork_env
rpc "$FORK_RPC_URL" anvil_mine "[\"$(printf '0x%x' "$1")\"]" >/dev/null
py 'import sys; print(int(sys.argv[1], 16))' "$(rpc "$FORK_RPC_URL" eth_blockNumber)"
