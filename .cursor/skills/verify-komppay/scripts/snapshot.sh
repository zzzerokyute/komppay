#!/usr/bin/env bash
# Print an anvil snapshot id. Pass it to revert.sh to roll the fork back to this point.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
load_fork_env
rpc "$FORK_RPC_URL" evm_snapshot
