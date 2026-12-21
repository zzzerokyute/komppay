#!/usr/bin/env bash
# Prove an old fork still works: run it 30 minutes or more after fork.sh, past the upstream's
# prune window. It mines blocks, then funds the last warmed burner with real $KOMP and has it
# approve and subscribe with its own key. Nothing is reverted, so the Subscribed event stays on
# the fork, under the account id keccak256("verify-komppay:age-check"). Evidence goes to
# artifacts/age-check/.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

load_fork_env
OUT="$ART/age-check"
rm -rf "$OUT"
mkdir -p "$OUT"
R="$FORK_RPC_URL"
num() { py 'import sys; print(int(sys.argv[1], 16))' "$1"; }
age=$(($(date +%s) - FORK_STARTED_AT))

doctor_rc=0
bash "$SKILL/scripts/doctor.sh" >"$OUT/doctor.log" 2>&1 || doctor_rc=$?
[[ $doctor_rc -eq 0 || $doctor_rc -eq 2 ]] || die "doctor.sh exit $doctor_rc; see $OUT/doctor.log"

head0="$(num "$(rpc "$R" eth_blockNumber)")"
head1="$(bash "$SKILL/scripts/mine.sh" 5)"
[[ "$head1" == "$((head0 + 5))" ]] || die "mine.sh 5 moved the head from $head0 to $head1"

# The last warmed burner: dev account 9. Well-known anvil test key, verification only.
burner="${KOMP_BURNERS##*,}"
key="$(fx cast wallet private-key --mnemonic "test test test test test test test test test test test junk" --mnemonic-index 9)"
[[ "$(fx cast wallet address "$key" | tr 'A-F' 'a-f')" == "$(tr 'A-F' 'a-f' <<<"$burner")" ]] || die "dev key 9 does not match $burner"
account_id="$(fx cast keccak "verify-komppay:age-check")"
whole="$(py 'import sys; print(int(sys.argv[1]) // 10**18)' "$KOMP_PRICE_WEI")"

fund_tx="$(bash "$SKILL/scripts/fund.sh" "$burner" "$whole" 2>"$OUT/fund.log")"
supply_before="$(num "$(rpc "$R" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x18160ddd\"},\"latest\"]")")"
approve_tx="$(fx cast send --rpc-url "$R" --private-key "$key" "$KOMP_TOKEN" 'approve(address,uint256)' \
  "$KOMPPAY_ADDRESS" "$KOMP_PRICE_WEI" --json | jq -r '(.data // .).transactionHash')"
sub="$(fx cast send --rpc-url "$R" --private-key "$key" "$KOMPPAY_ADDRESS" 'subscribe(bytes32,uint8,uint256)' \
  "$account_id" 1 "$KOMP_PRICE_WEI" --json)"
sub_tx="$(jq -r '(.data // .).transactionHash' <<<"$sub")"
[[ "$(jq -r '(.data // .).status' <<<"$sub")" == "0x1" ]] || die "subscribe failed: $sub"
supply_after="$(num "$(rpc "$R" eth_call "[{\"to\":\"$KOMP_TOKEN\",\"data\":\"0x18160ddd\"},\"latest\"]")")"
head2="$(bash "$SKILL/scripts/mine.sh" 3)"

# A brand-new address shows the limit: past the window it cannot be funded.
fresh="0x$(py 'import os; print(os.urandom(20).hex())')"
fresh_rc=0
bash "$SKILL/scripts/fund.sh" "$fresh" 1 >"$OUT/fresh-fund.log" 2>&1 || fresh_rc=$?

jq -n --argjson age "$age" --argjson doctor "$doctor_rc" --arg head0 "$head0" --arg head1 "$head1" \
  --arg head2 "$head2" --arg burner "$burner" --arg fund "$fund_tx" --arg approve "$approve_tx" \
  --arg subscribe "$sub_tx" --arg account "$account_id" --arg sb "$supply_before" --arg sa "$supply_after" \
  --argjson fresh_rc "$fresh_rc" \
  '{forkAgeSeconds: $age, doctorExit: $doctor, headBeforeMine: $head0, headAfterMine5: $head1,
    headAfterMine3: $head2, burner: $burner, accountId: $account,
    txs: {fund: $fund, approve: $approve, subscribe: $subscribe},
    totalSupply: {before: $sb, after: $sa}, freshAddressFundExit: $fresh_rc}' >"$OUT/summary.json"
cat "$OUT/summary.json"
echo "age-check: fork age ${age}s, mined, subscribed in $sub_tx; fresh-address fund exit $fresh_rc (non-zero past the window)" >&2
