# Shared paths and helpers for the verify-komppay scripts. Source it, do not run it.
# shellcheck shell=bash

SKILL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$SKILL/../../.." && pwd)"
RUN="$SKILL/run"
ART="$SKILL/artifacts"
FORK_ENV="$RUN/fork.env"

ANVIL_PORT="${KOMP_ANVIL_PORT:-8545}"
FORWARDER_PORT="${KOMP_FORWARDER_PORT:-8544}"
RPC_HOST="${KOMP_RPC_HOST:-rpc.mainnet.chain.robinhood.com}"
LOCAL_RPC="http://127.0.0.1:$ANVIL_PORT"
CHAIN_ID=4663
CHAIN_ID_HEX=0x1237
KOMP_TOKEN_DEFAULT=0x11582724a2ff273b156a88e349b453c6c4288ab4
DEAD=0x000000000000000000000000000000000000dEaD
TRANSFER_TOPIC=0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef
# EIP-2935 block-hash history contract. See fork.sh, step 3b.
HISTORY_STORAGE=0x0000F90827F1C53a10cb7A02335B175320002935

# Well-known anvil dev accounts (mnemonic "test test ... junk"). Verification only. They hold
# nothing on Robinhood mainnet that matters, and every anvil prints them at start.
DEV_KEY_0=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 # deployer
DEV_ADDR_0=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
DEV_ADDR_1=0x70997970C51812dc3A010C7d01b50e0d17dc79C8 # treasury, stands in for the treasury Safe
DEV_ADDR_2=0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC # owner, stands in for the owner Safe

mkdir -p "$RUN" "$ART"

log() { echo "[$(date -u +%H:%M:%S)] $(basename "$0"): $*" >&2; }
die() {
  echo "$(basename "$0"): $*" >&2
  exit 1
}

# Foundry comes from the repo's mise.toml, so run it from the repo root.
fx() { (cd "$REPO" && mise exec -- "$@"); }

# rpc <url> <method> <params-json>: print the result, fail on a JSON-RPC error.
rpc() {
  local url="$1" method="$2" params="${3:-[]}" out
  out="$(curl -sS -m "${RPC_TIMEOUT:-30}" -H 'content-type: application/json' \
    --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$method\",\"params\":$params}" "$url")" || return 1
  if [[ "$(jq -r 'has("error")' <<<"$out" 2>/dev/null)" != "false" ]]; then
    echo "rpc $method: $out" >&2
    return 1
  fi
  jq -c '.result' <<<"$out" | sed 's/^"//; s/"$//'
}

port_open() { (echo >"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

pid_alive() { [[ -f "$1" ]] && kill -0 "$(tr -d '[:space:]' <"$1")" 2>/dev/null; }

load_fork_env() {
  [[ -f "$FORK_ENV" ]] || die "no $FORK_ENV. Run scripts/fork.sh first."
  set -a
  # shellcheck disable=SC1090
  . "$FORK_ENV"
  set +a
}

# Python handles 256-bit integers. Arguments are passed, never spliced into code.
py() { python3 -I -c "$1" "${@:2}"; }

# wei_of <whole-KOMP>: whole tokens to wei, 18 decimals checked by the caller.
wei_of() { py 'import sys; print(int(sys.argv[1]) * 10**int(sys.argv[2]))' "$1" "${2:-18}"; }

# komp_balance <rpc> <token> <address>: balance in wei as a decimal string.
komp_balance() {
  local data out
  data="0x70a08231000000000000000000000000${3#0x}"
  # Past the upstream prune window this read fails for an address the fork has never touched.
  out="$(rpc "$1" eth_call "[{\"to\":\"$2\",\"data\":\"$data\"},\"latest\"]")" ||
    die "cannot read the \$KOMP balance of $3 on the fork. If doctor.sh exits 2, use an address from KOMP_BURNERS."
  py 'import sys; print(int(sys.argv[1], 16))' "$out"
}

# holder_for <rpc> <token> <min-wei>: a real holder with at least min-wei on the fork.
# Reuses run/holder while it still holds enough; otherwise scans the token's Transfer logs.
holder_for() {
  local url="$1" token="$2" min="$3" cached head line
  if [[ -f "$RUN/holder" ]]; then
    cached="$(tr -d '[:space:]' <"$RUN/holder")"
    if [[ -n "$cached" ]] && py 'import sys; sys.exit(0 if int(sys.argv[1]) >= int(sys.argv[2]) else 1)' \
      "$(komp_balance "$url" "$token" "$cached")" "$min"; then
      echo "$cached"
      return 0
    fi
  fi
  head="$(py 'import sys; print(int(sys.argv[1], 16))' "$(rpc "$url" eth_blockNumber)")"
  line="$(python3 -I "$SKILL/scripts/find_holder.py" "$url" "$token" "$min" "${FORK_BLOCK:-$head}")" || return 1
  echo "${line%% *}" >"$RUN/holder"
  echo "${line%% *}"
}

# komp_transfer <rpc> <token> <holder> <to> <wei>: impersonate the holder and send a real transfer.
# Gas for the holder comes from anvil_setBalance on native ETH only. Token storage is never written.
komp_transfer() {
  local url="$1" token="$2" holder="$3" to="$4" wei="$5" eth tx
  eth="$(rpc "$url" eth_getBalance "[\"$holder\",\"latest\"]")"
  if py 'import sys; sys.exit(0 if int(sys.argv[1], 16) < 10**17 else 1)' "$eth"; then
    rpc "$url" anvil_setBalance "[\"$holder\",\"0xde0b6b3a7640000\"]" >/dev/null
  fi
  rpc "$url" anvil_impersonateAccount "[\"$holder\"]" >/dev/null
  tx="$(send_from "$url" "$holder" "$token" "$(abi_call 0xa9059cbb "$to" "$wei")")" || {
    rpc "$url" anvil_stopImpersonatingAccount "[\"$holder\"]" >/dev/null
    die "transfer from $holder failed"
  }
  rpc "$url" anvil_stopImpersonatingAccount "[\"$holder\"]" >/dev/null
  echo "$tx"
}

# abi_call <selector> <arg>...: calldata for static arguments. A 20-byte 0x value is an
# address, a 32-byte 0x value is bytes32, anything else is a decimal integer.
abi_call() {
  py '
import sys
out = sys.argv[1]
for a in sys.argv[2:]:
    if a.startswith("0x"):
        out += a[2:].lower().rjust(64, "0")
    else:
        out += format(int(a), "064x")
print(out)' "$@"
}

# send_from <rpc> <from> <to> <calldata>: eth_sendTransaction from an unlocked or impersonated
# account. Prints the tx hash only when the receipt says success.
send_from() {
  local url="$1" from="$2" to="$3" data="$4" hash status
  hash="$(rpc "$url" eth_sendTransaction "[{\"from\":\"$from\",\"to\":\"$to\",\"data\":\"$data\"}]")" || return 1
  for _ in $(seq 1 40); do
    status="$(rpc "$url" eth_getTransactionReceipt "[\"$hash\"]" | jq -r '.status? // empty')"
    [[ -n "$status" ]] && break
    sleep 0.25
  done
  if [[ "$status" != "0x1" ]]; then
    echo "send_from: $hash status $status" >&2
    return 1
  fi
  echo "$hash"
}
