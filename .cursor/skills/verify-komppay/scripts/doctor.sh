#!/usr/bin/env bash
# Read-only check: is the fork worth driving? Exit 0 means yes. It sends no transactions.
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

# Warn when the upstream no longer serves state at the fork block. Then only state anvil has
# already cached works: the warmed burners in KOMP_BURNERS. Fresh addresses fail.
if pid_alive "$RUN/forwarder.pid"; then
  upstream="http://127.0.0.1:$FORWARDER_PORT"
else
  upstream="${KOMP_FORK_UPSTREAM:-https://$RPC_HOST}"
fi
if rpc "$upstream" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x18160ddd\"},\"$(printf '0x%x' "$FORK_BLOCK")\"]" >/dev/null 2>&1; then
  ok "upstream still serves state at block $FORK_BLOCK; fresh addresses work"
else
  echo "doctor: warn upstream no longer serves state at block $FORK_BLOCK (fork age $(($(date +%s) - FORK_STARTED_AT))s). Use the warmed burners in KOMP_BURNERS, or rerun cleanup.sh and fork.sh."
fi
