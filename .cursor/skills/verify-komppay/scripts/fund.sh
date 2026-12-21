#!/usr/bin/env bash
# fund.sh <address> <whole-KOMP-amount>
# Move real $KOMP from a real holder (impersonated on the fork) to <address>, and give <address>
# 1 ETH of gas from anvil dev account 0 when it has less than 0.1 ETH. Prints the transfer hash.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

[[ $# -eq 2 && "$1" =~ ^0x[0-9a-fA-F]{40}$ && "$2" =~ ^[0-9]+$ ]] || die "usage: fund.sh <address> <whole-KOMP-amount>"
to="$1"
load_fork_env

decimals="$(py 'import sys; print(int(sys.argv[1], 16))' "$(rpc "$FORK_RPC_URL" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x313ce567\"},\"latest\"]")")"
wei="$(wei_of "$2" "$decimals")"
holder="$(holder_for "$FORK_RPC_URL" "$KOMP_TOKEN" "$wei")" || die "no real holder with $2 KOMP on the fork"
before="$(komp_balance "$FORK_RPC_URL" "$KOMP_TOKEN" "$to")"
tx="$(komp_transfer "$FORK_RPC_URL" "$KOMP_TOKEN" "$holder" "$to" "$wei")"
after="$(komp_balance "$FORK_RPC_URL" "$KOMP_TOKEN" "$to")"
py 'import sys; sys.exit(0 if int(sys.argv[2]) - int(sys.argv[1]) == int(sys.argv[3]) else 1)' "$before" "$after" "$wei" ||
  die "balance of $to moved from $before to $after, want +$wei"

gas_tx=""
eth="$(rpc "$FORK_RPC_URL" eth_getBalance "[\"$to\",\"latest\"]")"
if py 'import sys; sys.exit(0 if int(sys.argv[1], 16) < 10**17 else 1)' "$eth"; then
  gas_tx="$(rpc "$FORK_RPC_URL" eth_sendTransaction "[{\"from\":\"$DEV_ADDR_0\",\"to\":\"$to\",\"value\":\"0xde0b6b3a7640000\"}]")"
fi

echo "fund: $2 KOMP from holder $holder to $to, tx $tx, balance $after wei${gas_tx:+, gas tx $gas_tx}" >&2
echo "$tx"
