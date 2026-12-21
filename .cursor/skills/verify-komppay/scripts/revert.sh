#!/usr/bin/env bash
# revert.sh <snapshot-id>: roll the fork back to a snapshot. anvil drops that snapshot and every
# later one, and every block and transaction after it. Prints the new head.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[[ $# -eq 1 && "$1" =~ ^0x[0-9a-fA-F]+$ ]] || die "usage: revert.sh <snapshot-id from snapshot.sh>"
load_fork_env
[[ "$(rpc "$FORK_RPC_URL" evm_revert "[\"$1\"]")" == "true" ]] || die "anvil refused to revert to $1 (unknown or already used)"
py 'import sys; print(int(sys.argv[1], 16))' "$(rpc "$FORK_RPC_URL" eth_blockNumber)"
