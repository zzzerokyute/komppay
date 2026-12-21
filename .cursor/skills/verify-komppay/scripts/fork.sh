#!/usr/bin/env bash
# Start anvil on a fork of Robinhood Chain mainnet, deploy KompPay with script/Deploy.s.sol,
# warm the burner accounts, and write run/fork.env. Idempotent while the fork is healthy.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

started="$(date +%s)"
KOMP_TOKEN="${KOMP_TOKEN:-$KOMP_TOKEN_DEFAULT}"
BURN_BPS="${KOMP_BURN_BPS:-0}"

if pid_alive "$RUN/anvil.pid" && [[ -f "$FORK_ENV" ]]; then
  rc=0
  bash "$SKILL/scripts/doctor.sh" >/dev/null 2>&1 || rc=$?
  if [[ $rc -eq 0 || $rc -eq 2 ]]; then
    log "fork already running$([[ $rc -eq 2 ]] && echo "; past the prune window, so only KOMP_BURNERS and state already read work")"
    cat "$FORK_ENV"
    exit 0
  fi
  die "anvil from an earlier run is alive but doctor.sh fails. Run scripts/cleanup.sh first."
fi
port_open "$ANVIL_PORT" && die "127.0.0.1:$ANVIL_PORT is in use by a process this skill did not start"
rm -f "$FORK_ENV"
# A failed launch leaves nothing running.
trap 'rc=$?; if [[ $rc -ne 0 ]]; then log "failed (exit $rc); stopping what this run started"; bash "$SKILL/scripts/cleanup.sh" >&2 || true; fi' EXIT

# --- 1. Upstream ------------------------------------------------------------
answers_chain() { [[ "$(RPC_TIMEOUT=15 rpc "$1" eth_chainId 2>/dev/null)" == "$CHAIN_ID_HEX" ]]; }

# Addresses for RPC_HOST from DNS over HTTPS, kept only if they answer chain id 4663 over TLS
# that is verified for RPC_HOST. The system resolver is not used.
doh_addresses() {
  local doh ip
  for doh in "https://1.1.1.1/dns-query" "https://8.8.8.8/resolve"; do
    curl -sS -m 10 -H 'accept: application/dns-json' "$doh?name=$RPC_HOST&type=A" 2>/dev/null |
      jq -r '.Answer[]? | select(.type == 1) | .data' 2>/dev/null || true
  done | sort -u | while read -r ip; do
    [[ -z "$ip" ]] && continue
    if [[ "$(curl -sS -m 15 --resolve "$RPC_HOST:443:$ip" -H 'content-type: application/json' \
      --data '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}' "https://$RPC_HOST/" 2>/dev/null |
      jq -r '.result' 2>/dev/null)" == "$CHAIN_ID_HEX" ]]; then
      echo "$ip"
    fi
  done
}

if [[ -n "${KOMP_FORK_UPSTREAM:-}" ]]; then
  answers_chain "$KOMP_FORK_UPSTREAM" || die "KOMP_FORK_UPSTREAM does not answer eth_chainId $CHAIN_ID"
  UPSTREAM="$KOMP_FORK_UPSTREAM"
  UPSTREAM_MODE=override
elif answers_chain "https://$RPC_HOST"; then
  UPSTREAM="https://$RPC_HOST"
  UPSTREAM_MODE=direct
else
  log "https://$RPC_HOST does not answer chain id $CHAIN_ID through the system resolver; resolving over DNS over HTTPS"
  mapfile -t ips < <(doh_addresses)
  ((${#ips[@]})) || die "no address for $RPC_HOST answered chain id $CHAIN_ID over verified TLS"
  if ! (pid_alive "$RUN/forwarder.pid" && answers_chain "http://127.0.0.1:$FORWARDER_PORT"); then
    port_open "$FORWARDER_PORT" && die "127.0.0.1:$FORWARDER_PORT is in use by a process this skill did not start"
    setsid nohup python3 -I "$SKILL/scripts/forwarder.py" 127.0.0.1 "$FORWARDER_PORT" "$RPC_HOST" "${ips[@]}" \
      >"$RUN/forwarder.log" 2>&1 </dev/null &
    echo $! >"$RUN/forwarder.pid"
    for _ in $(seq 1 40); do
      answers_chain "http://127.0.0.1:$FORWARDER_PORT" && break
      sleep 0.25
    done
  fi
  answers_chain "http://127.0.0.1:$FORWARDER_PORT" || die "forwarder on 127.0.0.1:$FORWARDER_PORT does not answer; see $RUN/forwarder.log"
  UPSTREAM="http://127.0.0.1:$FORWARDER_PORT"
  UPSTREAM_MODE="forwarder:${ips[*]}"
fi
log "upstream: $UPSTREAM_MODE"

# --- 2. Fork block ----------------------------------------------------------
# FORK_BLOCK=<n> pins a block, FORK_BLOCK=latest takes the head. Unset reuses the last pin from
# run/fork.block while the upstream still serves its state, else takes the head.
hexnum() { py 'import sys; print(int(sys.argv[1], 16))' "$1"; }
has_state() {
  rpc "$UPSTREAM" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x18160ddd\"},\"$(printf '0x%x' "$1")\"]" >/dev/null 2>&1
}
head_block="$(hexnum "$(rpc "$UPSTREAM" eth_blockNumber)")"
if [[ -n "${FORK_BLOCK:-}" && "${FORK_BLOCK}" != "latest" ]]; then
  fork_block="$FORK_BLOCK"
  has_state "$fork_block" || die "upstream has no state at block $fork_block (head $head_block). The public RPC keeps only recent state, roughly the last 5000 to 10000 blocks. Use FORK_BLOCK=latest, or set KOMP_FORK_UPSTREAM to an archive RPC."
elif [[ -z "${FORK_BLOCK:-}" && -f "$RUN/fork.block" ]] && has_state "$(cat "$RUN/fork.block")"; then
  fork_block="$(cat "$RUN/fork.block")"
  log "reusing pinned block $fork_block from run/fork.block"
else
  fork_block="$head_block"
fi
echo "$fork_block" >"$RUN/fork.block"
log "fork block $fork_block (upstream head $head_block)"

# --- 3. anvil ---------------------------------------------------------------
(
  cd "$REPO"
  exec setsid nohup mise exec -- anvil \
    --fork-url "$UPSTREAM" --fork-block-number "$fork_block" \
    --chain-id "$CHAIN_ID" --host 0.0.0.0 --port "$ANVIL_PORT" \
    --retries 10 --timeout 60000 --fork-retry-backoff 1000 \
    >"$RUN/anvil.log" 2>&1 </dev/null
) &
echo $! >"$RUN/anvil.pid"
for _ in $(seq 1 240); do
  [[ "$(RPC_TIMEOUT=5 rpc "$LOCAL_RPC" eth_chainId 2>/dev/null)" == "$CHAIN_ID_HEX" ]] && break
  pid_alive "$RUN/anvil.pid" || die "anvil exited; see $RUN/anvil.log"
  sleep 0.5
done
[[ "$(rpc "$LOCAL_RPC" eth_chainId)" == "$CHAIN_ID_HEX" ]] || die "anvil did not answer chain id $CHAIN_ID; see $RUN/anvil.log"
log "anvil up on 0.0.0.0:$ANVIL_PORT"

# --- 3b. Keep mining past the upstream's prune window ------------------------
# Before each block anvil runs the Prague block-hash system call, which writes one new slot of the
# EIP-2935 history contract. Robinhood Chain's copy keeps 393168 slots indexed by the block number,
# so every block touches a slot anvil has not read. anvil fetches it from the upstream at
# FORK_BLOCK, and the public RPC prunes that state after about 15 minutes. From then on every
# anvil_mine and every transaction fails. With no code at that address the system call touches no
# storage. Only a contract that reads old block hashes from this contract would see a difference;
# KompPay and the token do not. A pre-Prague --hardfork would also avoid the call, but it drops
# EIP-7702, which delegated wallets on this chain use.
rpc "$LOCAL_RPC" anvil_setCode "[\"$HISTORY_STORAGE\",\"0x\"]" >/dev/null
[[ "$(rpc "$LOCAL_RPC" eth_getCode "[\"$HISTORY_STORAGE\",\"latest\"]")" == "0x" ]] || die "could not clear the EIP-2935 history contract"

# --- 4. Deploy with the repo's own script -----------------------------------
# KOMP_BURN_BPS reaches forge only when the caller exported it, so an unset value tests the
# script's own default of 0.
rm -rf "$RUN/broadcast"
(
  cd "$REPO"
  KOMP_TOKEN="$KOMP_TOKEN" KOMP_TREASURY_SAFE="$DEV_ADDR_1" KOMP_OWNER_SAFE="$DEV_ADDR_2" \
    FOUNDRY_BROADCAST="$RUN/broadcast" \
    mise exec -- forge script script/Deploy.s.sol:Deploy \
    --rpc-url "$LOCAL_RPC" --broadcast --private-key "$DEV_KEY_0"
) >"$RUN/deploy.log" 2>&1 || die "forge script failed; see $RUN/deploy.log"
bjson="$RUN/broadcast/Deploy.s.sol/$CHAIN_ID/run-latest.json"
[[ -f "$bjson" ]] || die "no broadcast file at $bjson"
KOMPPAY_ADDRESS="$(jq -r '.transactions[] | select(.transactionType == "CREATE") | .contractAddress' "$bjson" | head -n1)"
deploy_tx="$(jq -r '.receipts[0].transactionHash' "$bjson")"
receipt="$(rpc "$LOCAL_RPC" eth_getTransactionReceipt "[\"$deploy_tx\"]")"
[[ "$(jq -r '.status' <<<"$receipt")" == "0x1" ]] || die "deploy receipt is not a success: $receipt"
KOMPPAY_ADDRESS="$(fx cast to-check-sum-address "$(jq -r '.contractAddress' <<<"$receipt")")"
KOMPPAY_START_BLOCK="$(hexnum "$(jq -r '.blockNumber' <<<"$receipt")")"

# The deployed contract must point at the real token, the treasury, and the burn share asked for.
got_token="$(fx cast call --rpc-url "$LOCAL_RPC" "$KOMPPAY_ADDRESS" 'token()(address)')"
got_treasury="$(fx cast call --rpc-url "$LOCAL_RPC" "$KOMPPAY_ADDRESS" 'treasury()(address)')"
got_owner="$(fx cast call --rpc-url "$LOCAL_RPC" "$KOMPPAY_ADDRESS" 'owner()(address)')"
got_bps="$(fx cast call --rpc-url "$LOCAL_RPC" "$KOMPPAY_ADDRESS" 'burnBps()(uint16)')"
[[ "${got_token,,}" == "${KOMP_TOKEN,,}" ]] || die "KompPay.token() is $got_token"
[[ "${got_treasury,,}" == "${DEV_ADDR_1,,}" ]] || die "KompPay.treasury() is $got_treasury"
[[ "${got_owner,,}" == "${DEV_ADDR_2,,}" ]] || die "KompPay.owner() is $got_owner"
[[ "$got_bps" == "$BURN_BPS" ]] || die "KompPay.burnBps() is $got_bps"
log "KompPay $KOMPPAY_ADDRESS at block $KOMPPAY_START_BLOCK (tx $deploy_tx)"

# --- 5. Warm the burner accounts --------------------------------------------
# The public RPC drops state older than about 10000 blocks (about 20 minutes). After that, anvil
# can no longer read token storage it has not read yet. One real fund, approve, and subscribe per
# burner account caches every slot that path touches, then a revert removes those transactions.
# anvil keeps the remote reads it cached across the revert.
price="$(fx cast call --rpc-url "$LOCAL_RPC" "$KOMPPAY_ADDRESS" 'price()(uint256)' | awk '{print $1}')"
sub_sel="$(fx cast sig 'subscribe(bytes32,uint8,uint256)')"
mapfile -t dev < <(rpc "$LOCAL_RPC" eth_accounts | jq -r '.[]')
burners=("${dev[@]:3:7}")
export FORK_BLOCK="$fork_block"
# Ask for a holder with ten times what the warm-up needs, so fund.sh can reuse it.
need="$(py 'import sys; print(int(sys.argv[1]) * int(sys.argv[2]) * 10)' "$price" "${#burners[@]}")"
holder="$(holder_for "$LOCAL_RPC" "$KOMP_TOKEN" "$need")" ||
  die "no real holder with enough \$KOMP found; see stderr"
snap="$(rpc "$LOCAL_RPC" evm_snapshot)"
for b in "${burners[@]}"; do
  komp_transfer "$LOCAL_RPC" "$KOMP_TOKEN" "$holder" "$b" "$price" >/dev/null
  send_from "$LOCAL_RPC" "$b" "$KOMP_TOKEN" "$(abi_call 0x095ea7b3 "$KOMPPAY_ADDRESS" "$price")" >/dev/null ||
    die "warm approve from $b failed"
  send_from "$LOCAL_RPC" "$b" "$KOMPPAY_ADDRESS" "$(abi_call "$sub_sel" "0x$(printf '%064x' 1)" 1 "$price")" >/dev/null ||
    die "warm subscribe from $b failed"
done
[[ "$(rpc "$LOCAL_RPC" evm_revert "[\"$snap\"]")" == "true" ]] || die "warm-up revert failed"
[[ "$(hexnum "$(rpc "$LOCAL_RPC" eth_blockNumber)")" == "$KOMPPAY_START_BLOCK" ]] || die "warm-up revert left extra blocks"
log "warmed ${#burners[@]} burner accounts with holder $holder, reverted"

# --- 6. fork.env ------------------------------------------------------------
lan_ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}' || true)"
tmp="$(mktemp "$RUN/fork.env.XXXXXX")"
{
  echo "FORK_RPC_URL=$LOCAL_RPC"
  [[ -n "$lan_ip" ]] && echo "FORK_RPC_URL_LAN=http://$lan_ip:$ANVIL_PORT"
  echo "CHAIN_ID=$CHAIN_ID"
  echo "FORK_BLOCK=$fork_block"
  echo "KOMP_TOKEN=$(fx cast to-check-sum-address "$KOMP_TOKEN")"
  echo "KOMPPAY_ADDRESS=$KOMPPAY_ADDRESS"
  echo "KOMPPAY_START_BLOCK=$KOMPPAY_START_BLOCK"
  echo "KOMP_TREASURY=$DEV_ADDR_1"
  echo "KOMP_OWNER=$DEV_ADDR_2"
  echo "KOMP_BURN_BPS=$BURN_BPS"
  echo "KOMP_PRICE_WEI=$price"
  echo "KOMP_HOLDER=$(fx cast to-check-sum-address "$holder")"
  echo "KOMP_BURNERS=$(IFS=,; echo "${burners[*]}")"
  echo "FORK_STARTED_AT=$(date +%s)"
} >"$tmp"
mv "$tmp" "$FORK_ENV"
log "wrote $FORK_ENV in $(($(date +%s) - started))s"
cat "$FORK_ENV"
