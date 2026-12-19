---
name: verify-komppay
description: Start a local anvil fork of Robinhood Chain with KompPay deployed by script/Deploy.s.sol and real $KOMP available, then prove a real subscribe, the 48-hour burn share timelock, and a snapshot revert on it. Use to give the web app or the payment service a chain to drive, or to check KompPay against the live token.
---

# Verify KompPay

This skill runs a fork of Robinhood Chain mainnet (chain id 4663) in anvil, deploys KompPay with the repository's own `script/Deploy.s.sol`, and points it at the real $KOMP token at `0x11582724a2ff273b156a88e349b453c6c4288ab4`. Tokens for a test wallet come from a real holder through anvil impersonation. Nothing mints $KOMP and nothing writes the token's storage.

Run it on Linux. Foundry 1.10.1 comes from the repo's `mise.toml`. The scripts also need `curl`, `jq`, `python3`, and bash 4 or later.

## Launch

From the repo root:

```bash
bash .cursor/skills/verify-komppay/scripts/fork.sh
```

The script:

1. Finds a working upstream for `rpc.mainnet.chain.robinhood.com`. See "Upstream" below.
2. Picks the fork block and starts `anvil` on `0.0.0.0:8545` with chain id 4663.
3. Clears the code of the EIP-2935 block-hash history contract (`0x0000F90827F1C53a10cb7A02335B175320002935`) on the fork, so new blocks never need upstream state. See "Fork age" below.
4. Runs `forge script script/Deploy.s.sol:Deploy --broadcast` with `KOMP_TOKEN` set to the real token, `KOMP_TREASURY_SAFE` set to anvil dev account 1, `KOMP_OWNER_SAFE` set to anvil dev account 2. `KOMP_BURN_BPS` reaches the script only when you export it, so by default the script's own default of 0 applies and the treasury gets every payment. Dev account 0 deploys. The dev accounts stand in for the treasury Safe and the owner Safe. A fork has no Safe to sign with. The broadcast record goes to `run/broadcast/`, so the repo's `broadcast/` stays clean.
5. Reads `token()`, `treasury()`, `owner()` and `burnBps()` back from the deployed contract and stops if any differ.
6. Warms the burner accounts (dev accounts 3 to 9). See "Fork age" below.
7. Writes `run/fork.env`.

From cold it took 23 seconds on the Ubuntu VM, with no cached holder and a new fork block. It is idempotent: while the fork is healthy a second run prints `run/fork.env` and exits 0. A failed run stops everything it started.

`run/fork.env` has these keys:

- `FORK_RPC_URL`: `http://127.0.0.1:8545`, for use inside the same machine.
- `FORK_RPC_URL_LAN`: the same anvil on this machine's LAN address, for another machine. Discovered at run time.
- `CHAIN_ID`: 4663.
- `FORK_BLOCK`: the upstream block the fork starts from.
- `KOMP_TOKEN`: the real $KOMP address.
- `KOMPPAY_ADDRESS`, `KOMPPAY_START_BLOCK`: the deployed contract and the block of its deploy transaction. Scan logs from this block.
- `KOMP_TREASURY`, `KOMP_OWNER`, `KOMP_BURN_BPS`: what the contract was deployed with.
- `KOMP_PRICE_WEI`: `price()` at deploy, 100000 KOMP.
- `KOMP_HOLDER`: the real holder that funds test wallets.
- `KOMP_BURNERS`: the warmed dev accounts, comma separated.
- `FORK_STARTED_AT`: unix time the fork was written.

It holds no secrets. A consumer loads it with `set -a; . run/fork.env; set +a`.

## Upstream

`fork.sh` tries these in order.

1. `KOMP_FORK_UPSTREAM`, when set. It is used as is, and must answer `eth_chainId` with 4663. Set it for an archive RPC or a private endpoint. Its value is not written to `run/`.
2. `https://rpc.mainnet.chain.robinhood.com` through the system resolver, when it answers `eth_chainId` with 4663.
3. A forwarder. Some networks resolve the RPC host to a block page. Then `fork.sh` resolves the host over DNS over HTTPS (Cloudflare `1.1.1.1`, then Google `8.8.8.8`), keeps each address that answers `eth_chainId` 4663 over TLS verified for the real host name, and starts `scripts/forwarder.py` on `127.0.0.1:8544`. The forwarder sends each request to those addresses with the real host name for SNI and certificate checks. It never turns TLS verification off. anvil forks from `http://127.0.0.1:8544`.

`KOMP_RPC_HOST`, `KOMP_ANVIL_PORT`, and `KOMP_FORWARDER_PORT` override the host and the two ports.

## Fork block and fork age

The public RPC is not an archive node. On 2026-12-18 it served state 5000 blocks back and not 10000 blocks back, and a fork block aged out about 14 minutes after it was the head. Older blocks answer `historical state ... is not available`.

- `FORK_BLOCK` unset: reuse the block in `run/fork.block` from the last run while the upstream still serves it, else take the head. A rerun within that window forks the same block and deploys KompPay at the same address with the same transaction hash.
- `FORK_BLOCK=<n>`: fork that block. It fails with a clear message when the upstream no longer has its state.
- `FORK_BLOCK=latest`: take the head.

anvil reads upstream state lazily, at the fork block. Once the upstream prunes that block, about 14 minutes after the fork starts, any read anvil has not cached fails with `historical state ... is not available`. Two things hit this.

- Every new block. Before each block anvil runs the Prague block-hash system call, which writes the EIP-2935 history contract. Robinhood Chain's copy keeps 393168 slots indexed by block number, so each block touches a slot anvil has never read. Left alone, every `anvil_mine` and every transaction fails after about 14 minutes. `fork.sh` sets that contract's code to empty on the fork, so the system call touches no storage and blocks build from local state for as long as anvil runs. Only a contract that reads old block hashes from that contract would notice. KompPay and the token do not. A pre-Prague `--hardfork` would also skip the call, but it drops EIP-7702, which delegated wallets on this chain use.
- The first read of any account or token balance slot nobody has touched yet, for example a brand-new wallet. This cannot be fixed without an archive upstream. `fork.sh` warms dev accounts 3 to 9: for each one it sends a real fund, approve and subscribe, then reverts all of them with a snapshot. anvil keeps the cached reads after the revert, so these accounts can be funded, approve and subscribe for as long as anvil runs. Use them as burner wallets for anything longer than about 14 minutes. A fresh random address works only while `doctor.sh` exits 0.

With an archive RPC in `KOMP_FORK_UPSTREAM` the second limit goes away.

The burner keys are the well-known anvil test keys, for verification only:

```bash
mise exec -- cast wallet private-key --mnemonic "test test test test test test test test test test test junk" --mnemonic-index 3
```

## Helpers

All of these read `run/fork.env`.

- `scripts/fund.sh <address> <whole-KOMP>`: impersonates `KOMP_HOLDER` (or finds another real holder from the token's Transfer logs when it runs short), sends a real `transfer`, checks the recipient balance rose by exactly that amount, and sends 1 ETH of gas from dev account 0 when the recipient has less than 0.1 ETH. Prints the transfer hash. The holder gets gas through `anvil_setBalance` on native ETH only.
- `scripts/snapshot.sh`: prints an anvil snapshot id.
- `scripts/revert.sh <id>`: rolls back to that snapshot and prints the new head. anvil drops that snapshot id, so it works once, and every block after it. It reverts everyone's transactions on this fork, not only yours.
- `scripts/mine.sh <n>`: mines n empty blocks and prints the new head.

## Doctor

```bash
bash .cursor/skills/verify-komppay/scripts/doctor.sh
```

Doctor sends no transactions. It checks that `run/anvil.pid` is alive, that `FORK_RPC_URL` and `FORK_RPC_URL_LAN` answer chain id 4663, that KompPay has code and `token()` is the real token, that the token answers `totalSupply()`, and that the EIP-2935 history contract has no code. Then it reads the balance of a random never-touched address.

- Exit 0: everything works, fresh wallets included.
- Exit 2: past the prune window. It prints `doctor: LIMIT` lines with the upstream's error. The fork still mines, and `KOMP_BURNERS` and every account already used still work. A fresh wallet does not.
- Exit 1: do not use the fork.

## Prove

```bash
bash .cursor/skills/verify-komppay/scripts/prove.sh
```

It writes `artifacts/prove/` and prints one line per check, then `PASS` or exits non-zero.

1. `1-token.json`: chain id 4663, and the token's `symbol()` (`KOMP`), `name()`, `decimals()` and `totalSupply()` from the fork.
2. A fresh wallet from `cast wallet new` is funded with exactly one month's price by `fund.sh`. It signs `approve` and `subscribe(accountId, 1, price)` with its own key. `2-subscribe-receipt.json` is the receipt with the `Subscribed` event. The checks: the event's account id, payer, months and amount; `burned` is `amount * burnBps / 10000`, with `burnBps` read from the contract; `burned + toTreasury` equals the amount; total supply fell by `burned`; the treasury rose by `toTreasury`; KompPay holds zero after; the expiry is the block time plus 30 days. At a `burnBps` of 0 it also checks that `burned` is 0, the treasury rose by the full amount, total supply did not change, and the receipt has no `Transfer` to the zero address.
3. It reverts to a snapshot taken before the funding. The fund, approve and subscribe receipts are gone, the head is back, and every balance, the total supply and the expiry are back.

`summary.json` holds every hash, balance and check. `fund.log` names the holder.

`prove.sh` reverts to its own snapshot at the end. That would also remove anyone else's work on the fork, so it refuses when the head has moved past `KOMPPAY_START_BLOCK`. Run it right after `fork.sh`, or set `KOMP_PROVE_SHARED=1` when a revert of the shared fork is fine.

## Timelock

```bash
bash .cursor/skills/verify-komppay/scripts/timelock.sh
```

It proves the 48-hour burn share timelock against the real token and writes `artifacts/timelock/`. Run it right after `fork.sh`, or set `KOMP_PROVE_SHARED=1`, for the same reason as `prove.sh`. `KOMP_TIMELOCK_BPS` sets the share to propose, 1 through 1000, 500 by default.

1. The owner (dev account 2) sends `proposeBurnBps`. An `executeBurnBps` call right after reverts with `BurnBpsNotReady`. A `proposeBurnBps` call from another account reverts with `OwnableUnauthorizedAccount`.
2. The first warmed burner pays one month. The burn is still the deployed share.
3. `evm_increaseTime` moves the clock by `BURN_BPS_DELAY` (48 hours) and `evm_mine` mines one block. The owner sends `executeBurnBps`, and `burnBps` becomes the proposed share.
4. The burner pays again. Total supply falls by `price * share / 10000`, the treasury gets the rest, and KompPay holds zero.

It then reverts to its own snapshot, so `burnBps` is back to the deployed share. `summary.json` holds the times, the two splits, and every check.

## Age check

```bash
bash .cursor/skills/verify-komppay/scripts/age-check.sh
```

Run it 30 minutes or more after `fork.sh`. It mines 5 blocks, funds the last warmed burner (dev account 9) with real $KOMP, has it approve and subscribe with its own key under the account id `keccak256("verify-komppay:age-check")`, mines 3 more, and tries to fund a brand-new address, which must fail past the window. Nothing is reverted, so the `Subscribed` event stays on the fork. Evidence goes to `artifacts/age-check/summary.json`.

## Forge tests

```bash
mise exec -- forge test
ROBINHOOD_RPC_URL=http://127.0.0.1:8544 mise exec -- forge test --match-contract KompPayForkTest
```

Without `ROBINHOOD_RPC_URL` the three fork tests skip. With the forwarder running they fork the live chain head and run. Use `https://rpc.mainnet.chain.robinhood.com` instead when it resolves correctly. Those tests use `deal`, which writes token storage. The real-holder path is `prove.sh`.

## What is not proven here

- The Safes. The fork uses dev accounts for the treasury and the owner.
- Ownership changes, `proposePrice`, and `cancelBurnBps` on the fork. The unit, invariant and Halmos tests cover them. `timelock.sh` covers `proposeBurnBps` and `executeBurnBps`.
- Anything after anvil stops. The fork is in memory. Rerun `fork.sh`.

## Cleanup

```bash
bash .cursor/skills/verify-komppay/scripts/cleanup.sh
```

Cleanup stops the anvil and the forwarder that `fork.sh` started, by their recorded process groups, and removes `run/fork.env`. It keeps `artifacts/` and `run/fork.block`. `run/` and `artifacts/` are gitignored.

When you copy this repo into a machine with `rsync --delete`, exclude `.cursor/skills/verify-komppay/run` and `.cursor/skills/verify-komppay/artifacts`, or the copy deletes a live `run/fork.env`.
