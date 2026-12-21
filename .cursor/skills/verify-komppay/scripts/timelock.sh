#!/usr/bin/env bash
# Prove the 48-hour burn share timelock on the fork and write the evidence to artifacts/timelock/:
#   1. the owner proposes a share; executeBurnBps reverts with BurnBpsNotReady
#   2. a payment during the wait uses the old share
#   3. after evm_increaseTime of 48 hours and one mined block the owner executes the share
#   4. a payment after that burns the new share with the real token
# It reverts to its own snapshot at the end, so burnBps is back to the deployed value. Like
# prove.sh it refuses to run on a fork that has moved past the deploy block unless
# KOMP_PROVE_SHARED=1. KOMP_TIMELOCK_BPS picks the share to propose, 1 through 1000, 500 by default.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

load_fork_env
bash "$SKILL/scripts/doctor.sh" >/dev/null || [[ $? -eq 2 ]] || die "doctor.sh fails; fix the fork first"
OUT="$ART/timelock"
rm -rf "$OUT"
mkdir -p "$OUT"
R="$FORK_RPC_URL"
BPS="${KOMP_TIMELOCK_BPS:-500}"
[[ "$BPS" =~ ^[0-9]+$ && "$BPS" -ge 1 && "$BPS" -le 1000 ]] || die "KOMP_TIMELOCK_BPS must be 1 through 1000"
num() { py 'import sys; print(int(sys.argv[1], 16))' "$1"; }
call() { fx cast call --rpc-url "$R" "$@" | awk '{print $1}'; }
bal() { komp_balance "$R" "$KOMP_TOKEN" "$1"; }
supply() { num "$(rpc "$R" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x18160ddd\"},\"latest\"]")"; }
calldata() { fx cast calldata "$@"; }
now() { num "$(rpc "$R" eth_getBlockByNumber '["latest",false]' | jq -r '.timestamp')"; }

head0="$(num "$(rpc "$R" eth_blockNumber)")"
if [[ "$head0" != "$KOMPPAY_START_BLOCK" && "${KOMP_PROVE_SHARED:-}" != "1" ]]; then
  die "the fork has moved to block $head0 past the deploy block $KOMPPAY_START_BLOCK; someone may be using it. Rerun cleanup.sh and fork.sh, or set KOMP_PROVE_SHARED=1 if a revert of their work is fine."
fi

# A warmed burner works past the prune window. anvil unlocks the dev accounts, so send_from signs.
payer="${KOMP_BURNERS%%,*}"
owner="$KOMP_OWNER"
price="$(call "$KOMPPAY_ADDRESS" 'price()(uint256)')"
delay="$(call "$KOMPPAY_ADDRESS" 'BURN_BPS_DELAY()(uint256)')"
bps0="$(call "$KOMPPAY_ADDRESS" 'burnBps()(uint16)')"
[[ "$bps0" != "$BPS" ]] || die "burnBps is already $BPS; set KOMP_TIMELOCK_BPS to another share"
decimals="$(call "$KOMP_TOKEN" 'decimals()(uint8)')"
whole="$(py 'import sys; print(2 * int(sys.argv[1]) // 10**int(sys.argv[2]))' "$price" "$decimals")"
account_id="$(fx cast keccak "verify-komppay:timelock")"
sub_data="$(calldata 'subscribe(bytes32,uint8,uint256)' "$account_id" 1 "$price")"

# pay <name>: one month from the payer. Prints "burned toTreasury supplyDrop treasuryRise held".
pay() {
  local s0 t0 tx receipt topic0 data
  s0="$(supply)"
  t0="$(bal "$KOMP_TREASURY")"
  tx="$(send_from "$R" "$payer" "$KOMPPAY_ADDRESS" "$sub_data")" || die "subscribe $1 failed"
  receipt="$(rpc "$R" eth_getTransactionReceipt "[\"$tx\"]")"
  echo "$receipt" | jq . >"$OUT/$1-receipt.json"
  topic0="$(fx cast keccak 'Subscribed(bytes32,address,uint8,uint256,uint256,uint256,uint256)')"
  data="$(jq -r --arg a "${KOMPPAY_ADDRESS,,}" --arg t "$topic0" \
    '[.logs[] | select((.address|ascii_downcase) == $a and .topics[0] == $t)] | first | .data' <<<"$receipt")"
  [[ "$data" != "null" ]] || die "no Subscribed event in $tx"
  py '
import sys
d = sys.argv[1][2:]
burned, to_treasury = int(d[128:192], 16), int(d[192:256], 16)
print(burned, to_treasury, int(sys.argv[2]) - int(sys.argv[3]), int(sys.argv[5]) - int(sys.argv[4]), sys.argv[6])' \
    "$data" "$s0" "$(supply)" "$t0" "$(bal "$KOMP_TREASURY")" "$(bal "$KOMPPAY_ADDRESS")"
}

snap="$(rpc "$R" evm_snapshot)"
bash "$SKILL/scripts/fund.sh" "$payer" "$whole" >/dev/null 2>"$OUT/fund.log"
send_from "$R" "$payer" "$KOMP_TOKEN" "$(calldata 'approve(address,uint256)' "$KOMPPAY_ADDRESS" \
  "$(py 'import sys; print(2 * int(sys.argv[1]))' "$price")")" >/dev/null || die "approve failed"

# --- 1. Propose, then execute too early ------------------------------------
propose_tx="$(send_from "$R" "$owner" "$KOMPPAY_ADDRESS" "$(calldata 'proposeBurnBps(uint16)' "$BPS")")" ||
  die "proposeBurnBps from the owner failed"
proposed="$(call "$KOMPPAY_ADDRESS" 'proposedBurnBps()(uint16)')"
effective_at="$(call "$KOMPPAY_ADDRESS" 'burnBpsEffectiveAt()(uint256)')"
proposed_at="$(now)"
not_ready="$(fx cast sig 'BurnBpsNotReady(uint256)')"
unauthorized="$(fx cast sig 'OwnableUnauthorizedAccount(address)')"
early_err="$(rpc "$R" eth_call "[{\"from\":\"$owner\",\"to\":\"$KOMPPAY_ADDRESS\",\"data\":\"$(calldata 'executeBurnBps()')\"},\"latest\"]" 2>&1 >/dev/null || true)"
stranger_err="$(rpc "$R" eth_call "[{\"from\":\"$payer\",\"to\":\"$KOMPPAY_ADDRESS\",\"data\":\"$(calldata 'proposeBurnBps(uint16)' 0)\"},\"latest\"]" 2>&1 >/dev/null || true)"
log "1. proposed $BPS at $proposed_at, effective at $effective_at; early execute: $early_err"

# --- 2. Pay during the wait --------------------------------------------------
pay 2-during-wait >"$OUT/2-split.txt"
read -r w_burned w_treasury w_drop w_rise w_held <"$OUT/2-split.txt"
log "2. during the wait: burned $w_burned, treasury +$w_rise"

# --- 3. Wait 48 hours and execute -------------------------------------------
rpc "$R" evm_increaseTime "[$delay]" >/dev/null
rpc "$R" evm_mine >/dev/null
execute_tx="$(send_from "$R" "$owner" "$KOMPPAY_ADDRESS" "$(calldata 'executeBurnBps()')")" || die "executeBurnBps failed after the wait"
executed_at="$(now)"
bps1="$(call "$KOMPPAY_ADDRESS" 'burnBps()(uint16)')"
effective_after="$(call "$KOMPPAY_ADDRESS" 'burnBpsEffectiveAt()(uint256)')"
log "3. executed at $executed_at; burnBps $bps1"

# --- 4. Pay at the new share -------------------------------------------------
pay 4-after-execute >"$OUT/4-split.txt"
read -r a_burned a_treasury a_drop a_rise a_held <"$OUT/4-split.txt"
log "4. after execute: burned $a_burned, treasury +$a_rise"

head_after_revert="$(bash "$SKILL/scripts/revert.sh" "$snap")"
bps_reverted="$(call "$KOMPPAY_ADDRESS" 'burnBps()(uint16)')"

export BPS bps0 bps1 bps_reverted price delay proposed effective_at proposed_at executed_at effective_after \
  early_err not_ready unauthorized stranger_err w_burned w_treasury w_drop w_rise w_held a_burned a_treasury a_drop a_rise a_held \
  head0 head_after_revert propose_tx execute_tx payer owner
python3 -I - "$OUT" <<'PY'
import json, os, sys
e = os.environ
I = lambda k: int(e[k])
price, bps0, bps = I("price"), I("bps0"), I("BPS")
checks = {
    "the delay is 48 hours": I("delay") == 48 * 3600,
    "proposal stored": I("proposed") == bps,
    "effectiveAt is proposal time + 48 hours": I("effective_at") == I("proposed_at") + I("delay"),
    "execute before 48 hours reverts BurnBpsNotReady": e["not_ready"][2:].lower() in e["early_err"].lower(),
    "a non-owner cannot propose": e["unauthorized"][2:].lower() in e["stranger_err"].lower(),
    "during the wait: burned is the old share": I("w_burned") == price * bps0 // 10000 == I("w_drop"),
    "during the wait: treasury rose by the rest": I("w_rise") == I("w_treasury") == price - I("w_burned"),
    "during the wait: KompPay holds zero": I("w_held") == 0,
    "execute after 48 hours sets burnBps": I("bps1") == bps,
    "execute clears the proposal": I("effective_after") == 0,
    "after execute: burned is the new share": I("a_burned") == price * bps // 10000 == I("a_drop"),
    "after execute: the burn is above 0": I("a_burned") > 0,
    "after execute: treasury rose by the rest": I("a_rise") == I("a_treasury") == price - I("a_burned"),
    "after execute: KompPay holds zero": I("a_held") == 0,
    "revert: burnBps back to the deployed share": I("bps_reverted") == bps0,
    "revert: head back": I("head_after_revert") == I("head0"),
}
summary = {
    "result": "PASS" if all(checks.values()) else "FAIL",
    "owner": e["owner"],
    "payer": e["payer"],
    "burnBps": {"deployed": bps0, "proposed": bps, "executed": I("bps1"), "afterRevert": I("bps_reverted")},
    "times": {"proposedAt": I("proposed_at"), "effectiveAt": I("effective_at"), "executedAt": I("executed_at")},
    "earlyExecuteError": e["early_err"],
    "duringWait": {"burned": e["w_burned"], "toTreasury": e["w_treasury"]},
    "afterExecute": {"burned": e["a_burned"], "toTreasury": e["a_treasury"]},
    "txs": {"propose": e["propose_tx"], "execute": e["execute_tx"]},
    "checks": checks,
}
with open(os.path.join(sys.argv[1], "summary.json"), "w") as f:
    json.dump(summary, f, indent=2)
for name, ok in checks.items():
    print(("ok   " if ok else "FAIL ") + name)
print(summary["result"])
sys.exit(0 if summary["result"] == "PASS" else 1)
PY
