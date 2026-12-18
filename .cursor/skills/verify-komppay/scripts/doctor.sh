#!/usr/bin/env bash
# Read-only check: is the fork worth driving? It sends no transactions.
# Exit 0: everything works. Exit 2: the fork mines and the warmed burners work, but a
# never-touched account cannot be read any more. Exit 1: do not use the fork.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

fail() {
  echo "doctor: FAIL $*" >&2
  exit 1
}
ok() { echo "doctor: ok $*"; }

[[ -f "$FORK_ENV" ]] || fail "no run/fork.env; run scripts/fork.sh"
load_fork_env
pid_alive "$RUN/anvil.pid" || fail "run/anvil.pid is not a live process"
ok "anvil pid $(cat "$RUN/anvil.pid") alive"

[[ "$(rpc "$FORK_RPC_URL" eth_chainId)" == "$CHAIN_ID_HEX" ]] || fail "$FORK_RPC_URL does not answer chain id $CHAIN_ID"
ok "chain id $CHAIN_ID at $FORK_RPC_URL"

if [[ -n "${FORK_RPC_URL_LAN:-}" ]]; then
  [[ "$(rpc "$FORK_RPC_URL_LAN" eth_chainId)" == "$CHAIN_ID_HEX" ]] || fail "$FORK_RPC_URL_LAN does not answer"
  ok "LAN url answers"
fi

code="$(rpc "$FORK_RPC_URL" eth_getCode "[\"$KOMPPAY_ADDRESS\",\"latest\"]")"
[[ ${#code} -gt 2 ]] || fail "no code at KOMPPAY_ADDRESS $KOMPPAY_ADDRESS"
got="$(rpc "$FORK_RPC_URL" eth_call "[{\"to\":\"$KOMPPAY_ADDRESS\",\"data\":\"0xfc0c546a\"},\"latest\"]")"
[[ "${got: -40}" == "$(tr 'A-F' 'a-f' <<<"${KOMP_TOKEN:2}")" ]] || fail "KompPay.token() is $got, want $KOMP_TOKEN"
ok "KompPay $KOMPPAY_ADDRESS points at $KOMP_TOKEN"

supply="$(rpc "$FORK_RPC_URL" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x18160ddd\"},\"latest\"]")"
[[ ${#supply} -eq 66 ]] || fail "token totalSupply() did not answer: $supply"
ok "token totalSupply() $(py 'import sys; print(int(sys.argv[1], 16))' "$supply")"

head="$(py 'import sys; print(int(sys.argv[1], 16))' "$(rpc "$FORK_RPC_URL" eth_blockNumber)")"
ok "head $head, fork block $FORK_BLOCK, KompPay start block $KOMPPAY_START_BLOCK"

# Mining must not depend on the upstream. fork.sh clears the EIP-2935 history contract; if it
# has code again, every block will fail once the upstream prunes the fork block's state.
[[ "$(rpc "$FORK_RPC_URL" eth_getCode "[\"$HISTORY_STORAGE\",\"latest\"]")" == "0x" ]] ||
  fail "the EIP-2935 history contract at $HISTORY_STORAGE has code, so mining will stop once the upstream prunes block $FORK_BLOCK; rerun cleanup.sh and fork.sh"
ok "EIP-2935 history contract cleared; new blocks need no upstream state"

# Any state anvil has not read yet is fetched from the upstream at the fork block. A brand-new
# random address is such a read. Exit 2 when it fails: the fork still mines, and the warmed
# burners in KOMP_BURNERS and every account already touched still work, but a fresh wallet does not.
probe="0x$(py 'import os; print(os.urandom(20).hex())')"
age=$(($(date +%s) - FORK_STARTED_AT))
if err="$(rpc "$FORK_RPC_URL" eth_getBalance "[\"$probe\",\"latest\"]" 2>&1)"; then
  ok "a never-touched account reads fine (fork age ${age}s); fresh wallets work"
else
  echo "doctor: LIMIT past the upstream prune window (fork age ${age}s). A never-touched account fails to read:" >&2
  echo "doctor: LIMIT $err" >&2
  echo "doctor: LIMIT use only KOMP_BURNERS and accounts already used on this fork, or rerun cleanup.sh and fork.sh" >&2
  exit 2
fi
