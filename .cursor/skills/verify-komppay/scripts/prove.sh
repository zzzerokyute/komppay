#!/usr/bin/env bash
# Prove the fork end to end and write the evidence to artifacts/prove/:
#   1. the real token answers symbol() and totalSupply() on chain id 4663
#   2. a fresh wallet funded with real $KOMP approves and subscribes; the split adds up on chain.
#      At burnBps 0 the treasury gets the whole payment and nothing goes to the zero address.
#   3. snapshot then revert removes those transactions and restores every balance
# It takes a snapshot before it starts and reverts to it at the end, so it leaves the fork as it
# found it. That revert would also remove anyone else's transactions made meanwhile, so it refuses
# to run on a fork that has moved past the deploy block unless KOMP_PROVE_SHARED=1.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

load_fork_env
bash "$SKILL/scripts/doctor.sh" >/dev/null || die "doctor.sh fails; fix the fork first"
OUT="$ART/prove"
rm -rf "$OUT"
mkdir -p "$OUT"
R="$FORK_RPC_URL"
num() { py 'import sys; print(int(sys.argv[1], 16))' "$1"; }
call() { fx cast call --rpc-url "$R" "$@" | awk '{print $1}'; }
bal() { komp_balance "$R" "$KOMP_TOKEN" "$1"; }
supply() { num "$(rpc "$R" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x18160ddd\"},\"latest\"]")"; }

# Foundry 1.10 wraps --json output as {schema_version, success, data}; `(.data // .)` reads both shapes.
head0="$(num "$(rpc "$R" eth_blockNumber)")"
if [[ "$head0" != "$KOMPPAY_START_BLOCK" && "${KOMP_PROVE_SHARED:-}" != "1" ]]; then
  die "the fork has moved to block $head0 past the deploy block $KOMPPAY_START_BLOCK; someone may be using it. Rerun cleanup.sh and fork.sh, or set KOMP_PROVE_SHARED=1 if a revert of their work is fine."
fi

# --- 1. Token ---------------------------------------------------------------
chain="$(num "$(rpc "$R" eth_chainId)")"
symbol="$(fx cast call --rpc-url "$R" "$KOMP_TOKEN" 'symbol()(string)' | tr -d '"')"
name="$(fx cast call --rpc-url "$R" "$KOMP_TOKEN" 'name()(string)' | tr -d '"')"
decimals="$(call "$KOMP_TOKEN" 'decimals()(uint8)')"
supply0="$(supply)"
jq -n --arg chain "$chain" --arg symbol "$symbol" --arg name "$name" --arg decimals "$decimals" \
  --arg supply "$supply0" --arg token "$KOMP_TOKEN" --arg block "$FORK_BLOCK" \
  '{chainId: ($chain|tonumber), token: $token, symbol: $symbol, name: $name, decimals: ($decimals|tonumber), totalSupply: $supply, forkBlock: ($block|tonumber)}' \
  >"$OUT/1-token.json"
[[ "$chain" == "$CHAIN_ID" && "$symbol" == "KOMP" && "$supply0" != "0" ]] || die "token check failed: $(cat "$OUT/1-token.json")"
log "1. chain $chain, $symbol, totalSupply $supply0"

# --- 2. Fresh wallet subscribes ---------------------------------------------
wallet="$(fx cast wallet new --json)"
payer="$(jq -r '(.data // .)[0].address' <<<"$wallet")"
payer_key="$(jq -r '(.data // .)[0].private_key' <<<"$wallet")"
umask 077
echo "$payer_key" >"$RUN/prove-payer.key" # throwaway key, only ever used on this fork
price="$(call "$KOMPPAY_ADDRESS" 'price()(uint256)')"
burn_bps="$(call "$KOMPPAY_ADDRESS" 'burnBps()(uint16)')"
whole="$(py 'import sys; print(int(sys.argv[1]) // 10**int(sys.argv[2]))' "$price" "$decimals")"
account_id="$(fx cast keccak "verify-komppay:$payer")"

snap="$(rpc "$R" evm_snapshot)"
pre_payer="$(bal "$payer")"
pre_treasury="$(bal "$KOMP_TREASURY")"
pre_pay="$(bal "$KOMPPAY_ADDRESS")"
pre_expiry="$(call "$KOMPPAY_ADDRESS" 'expiresAt(bytes32)(uint256)' "$account_id")"

fund_tx="$(bash "$SKILL/scripts/fund.sh" "$payer" "$whole" 2>"$OUT/fund.log")"
funded="$(bal "$payer")"
approve_tx="$(fx cast send --rpc-url "$R" --private-key "$payer_key" "$KOMP_TOKEN" \
  'approve(address,uint256)' "$KOMPPAY_ADDRESS" "$price" --json | jq -r '(.data // .).transactionHash')"
supply1="$(supply)"
sub_json="$(fx cast send --rpc-url "$R" --private-key "$payer_key" "$KOMPPAY_ADDRESS" \
  'subscribe(bytes32,uint8,uint256)' "$account_id" 1 "$price" --json)"
sub_tx="$(jq -r '(.data // .).transactionHash' <<<"$sub_json")"
[[ "$(jq -r '(.data // .).status' <<<"$sub_json")" == "0x1" ]] || die "subscribe failed: $sub_json"
receipt="$(rpc "$R" eth_getTransactionReceipt "[\"$sub_tx\"]")"
echo "$receipt" | jq . >"$OUT/2-subscribe-receipt.json"
topic0="$(fx cast keccak 'Subscribed(bytes32,address,uint8,uint256,uint256,uint256,uint256)')"
event="$(jq -c --arg a "${KOMPPAY_ADDRESS,,}" --arg t "$topic0" \
  '[.logs[] | select((.address|ascii_downcase) == $a and .topics[0] == $t)] | first' <<<"$receipt")"
[[ "$event" != "null" ]] || die "no Subscribed event in $sub_tx"
zero_topic="0x$(printf '%064d' 0)"
burn_logs="$(jq --arg a "${KOMP_TOKEN,,}" --arg t "$TRANSFER_TOPIC" --arg z "$zero_topic" \
  '[.logs[] | select((.address|ascii_downcase) == $a and .topics[0] == $t and .topics[2] == $z)] | length' <<<"$receipt")"

post_payer="$(bal "$payer")"
post_treasury="$(bal "$KOMP_TREASURY")"
post_pay="$(bal "$KOMPPAY_ADDRESS")"
supply2="$(supply)"
post_expiry="$(call "$KOMPPAY_ADDRESS" 'expiresAt(bytes32)(uint256)' "$account_id")"
sub_block="$(num "$(jq -r '.blockNumber' <<<"$receipt")")"
sub_time="$(num "$(rpc "$R" eth_getBlockByNumber "[\"$(printf '0x%x' "$sub_block")\",false]" | jq -r '.timestamp')")"

# --- 3. Revert --------------------------------------------------------------
head_before_revert="$(num "$(rpc "$R" eth_blockNumber)")"
head_after_revert="$(bash "$SKILL/scripts/revert.sh" "$snap")"
gone_sub="$(rpc "$R" eth_getTransactionReceipt "[\"$sub_tx\"]")"
gone_approve="$(rpc "$R" eth_getTransactionReceipt "[\"$approve_tx\"]")"
gone_fund="$(rpc "$R" eth_getTransactionReceipt "[\"$fund_tx\"]")"
rev_payer="$(bal "$payer")"
rev_treasury="$(bal "$KOMP_TREASURY")"
rev_pay="$(bal "$KOMPPAY_ADDRESS")"
rev_supply="$(supply)"
rev_expiry="$(call "$KOMPPAY_ADDRESS" 'expiresAt(bytes32)(uint256)' "$account_id")"

# --- Checks and evidence ----------------------------------------------------
export payer account_id price burn_bps burn_logs fund_tx approve_tx sub_tx event KOMPPAY_ADDRESS KOMP_TREASURY \
  pre_payer pre_treasury pre_pay pre_expiry funded supply0 supply1 supply2 post_payer post_treasury post_pay \
  post_expiry sub_block sub_time head0 head_before_revert head_after_revert gone_sub gone_approve gone_fund \
  rev_payer rev_treasury rev_pay rev_supply rev_expiry snap FORK_BLOCK FORK_STARTED_AT
python3 -I - "$OUT" <<'PY'
import json, os, sys, time
e = os.environ
I = lambda k: int(e[k])
ev = json.loads(e["event"])
words = [int(ev["data"][2 + 64 * i: 2 + 64 * (i + 1)], 16) for i in range(5)]
months, amount, burned, to_treasury, new_expiry = words
price = I("price")
checks = {
    "event accountId matches": ev["topics"][1] == e["account_id"],
    "event payer matches": int(ev["topics"][2], 16) == int(e["payer"], 16),
    "event months is 1": months == 1,
    "event amount is the price": amount == price,
    "burned is amount * burnBps / 10000": burned == amount * I("burn_bps") // 10000,
    "burned + toTreasury == amount": burned + to_treasury == amount,
    "totalSupply fell by burned": I("supply1") - I("supply2") == burned,
    "treasury rose by toTreasury": I("post_treasury") - I("pre_treasury") == to_treasury,
    "KompPay holds zero after": I("post_pay") == 0,
    "payer paid the amount": I("funded") - I("post_payer") == amount,
    "payer was fresh (zero KOMP before funding)": I("pre_payer") == 0,
    "fund moved exactly the price": I("funded") - I("pre_payer") == price,
    "funding did not change totalSupply": I("supply0") == I("supply1"),
    "expiry is block time + 30 days": new_expiry == I("sub_time") + 30 * 86400 == I("post_expiry"),
    "revert: subscribe receipt gone": e["gone_sub"] == "null",
    "revert: approve receipt gone": e["gone_approve"] == "null",
    "revert: fund receipt gone": e["gone_fund"] == "null",
    "revert: head back to snapshot block": I("head_after_revert") == I("head0"),
    "revert: payer balance back": I("rev_payer") == I("pre_payer"),
    "revert: treasury balance back": I("rev_treasury") == I("pre_treasury"),
    "revert: KompPay balance back": I("rev_pay") == I("pre_pay"),
    "revert: totalSupply back": I("rev_supply") == I("supply0"),
    "revert: expiry back": I("rev_expiry") == I("pre_expiry"),
}
if I("burn_bps") == 0:
    checks["burnBps 0: burned is 0"] = burned == 0
    checks["burnBps 0: treasury rose by the full amount"] = I("post_treasury") - I("pre_treasury") == amount
    checks["burnBps 0: no Transfer to the zero address"] = I("burn_logs") == 0
    checks["burnBps 0: totalSupply unchanged"] = I("supply1") == I("supply2")
else:
    checks["burnBps above 0: burned is above 0"] = burned > 0
summary = {
    "result": "PASS" if all(checks.values()) else "FAIL",
    "forkBlock": I("FORK_BLOCK"),
    "forkAgeSeconds": int(time.time()) - I("FORK_STARTED_AT"),
    "payer": e["payer"],
    "accountId": e["account_id"],
    "txs": {"fund": e["fund_tx"], "approve": e["approve_tx"], "subscribe": e["sub_tx"]},
    "subscribeBlock": I("sub_block"),
    "burnBps": I("burn_bps"),
    "zeroAddressTransfers": I("burn_logs"),
    "Subscribed": {"months": months, "amount": str(amount), "burned": str(burned),
                   "toTreasury": str(to_treasury), "newExpiry": new_expiry},
    "balances": {
        "totalSupply": {"before": e["supply1"], "after": e["supply2"], "afterRevert": e["rev_supply"]},
        "treasury": {"before": e["pre_treasury"], "after": e["post_treasury"], "afterRevert": e["rev_treasury"]},
        "kompPay": {"before": e["pre_pay"], "after": e["post_pay"], "afterRevert": e["rev_pay"]},
        "payer": {"beforeFund": e["pre_payer"], "funded": e["funded"], "after": e["post_payer"], "afterRevert": e["rev_payer"]},
    },
    "revert": {"snapshot": e["snap"], "headBefore": I("head_before_revert"), "headAfter": I("head_after_revert"),
               "subscribeReceiptAfterRevert": e["gone_sub"]},
    "checks": checks,
}
with open(os.path.join(sys.argv[1], "summary.json"), "w") as f:
    json.dump(summary, f, indent=2)
for name, ok in checks.items():
    print(("ok   " if ok else "FAIL ") + name)
print(summary["result"])
sys.exit(0 if summary["result"] == "PASS" else 1)
PY
