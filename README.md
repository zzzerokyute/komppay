<div align="center">

<img src="assets/banner.svg" alt="komppay. months paid in komp." width="100%" />

![License: MIT OR Apache-2.0](https://img.shields.io/badge/License-MIT_OR_Apache--2.0-blue?style=flat-square)
![solc 0.8.28](https://img.shields.io/badge/solc-0.8.28-363636?style=flat-square)
![Foundry 1.10.1](https://img.shields.io/badge/Foundry-1.10.1-FFDB1C?style=flat-square)

# komppay

<p>
  <b>Months paid in KOMP.</b> One contract sells months for a price the owner sets by hand. It sends each payment to a treasury Safe. A burn share starts at 0 and can rise to at most 10%, only after a 48-hour wait.
</p>

</div>

---

## What it is

komppay is one contract. The bytecode stays as deployed. There is no withdraw function. The owner, set in the constructor, can change the monthly price and the burn share, each after a 48-hour wait, and cannot change anything else. The treasury is set in the constructor and never changes.

A payer calls `subscribe` with an account id, a month count, and the most they will pay per month. The stored price starts at 100,000 KOMP. The call reverts when the stored price is above that cap. The contract pulls the stored price times the month count. It burns `burnBps` of that payment with `burn(uint256)` and sends everything else it holds to the treasury, including tokens already held. At a `burnBps` of 0 the treasury gets the whole payment. The account id's expiry then moves forward by 30 days for each month. Months already paid keep their expiry when the price changes.

`burnBps` is in basis points, so 500 burns 5%. It is at most 1000, which is 10%. The deploy script sets it to 0 unless you pass another value. At 0 the contract makes no burn call. Above 0 it checks that the burn lowered its balance by exactly the burn share, and reverts otherwise.

The owner proposes a new price, waits 48 hours, and then applies it with `applyPrice`. The new price has to be from half the current price through double the current price, and it cannot be 0. A second proposal replaces the pending one and starts the 48 hours again. The owner can cancel a pending proposal. Ownership moves in two steps, and the owner cannot renounce it.

The owner changes `burnBps` with the same two steps. `proposeBurnBps` stores the new share, `executeBurnBps` applies it 48 hours later, and `cancelBurnBps` drops it. A second proposal replaces the pending one and starts the 48 hours again. Payments made during the wait use the old share.

Anyone can pay for any account id, including the zero id. The id is an opaque 32-byte value. The contract stores no personal data.

## How it works

```mermaid
flowchart LR
  Payer["Payer"] --> Cap["Require price at or under the cap"]
  Cap --> Pull["Pull the price"]
  Pull --> Fee["Require the full amount"]
  Fee --> Share{"burnBps above 0?"}
  Share -- "no, the default" --> Treasury["Send the balance to the treasury Safe"]
  Share -- yes --> Burn["Burn the burnBps share and require the balance to drop by it"]
  Burn --> Treasury
  Treasury --> Empty["Require a zero balance"]
  Empty --> Expiry["Extend expiry"]
```

```mermaid
flowchart LR
  Owner["Owner Safe, 2-of-3"] --> Propose["proposePrice or proposeBurnBps"]
  Propose --> Wait["Wait 48 hours"]
  Wait --> Apply["applyPrice or executeBurnBps"]
  Propose --> Cancel["cancelPrice or cancelBurnBps"]
```

The token, the treasury, the first owner, and the first burn share are chosen when the contract is deployed. In Phase 1 the treasury and the owner are the same 2-of-3 Safe multisig. `subscribe` writes the new expiry after the treasury transfer. A reentrant `subscribe` reverts.

When the account is still current, new months are added to the old expiry. When the old expiry is already past, the new months start at the current time. A purchase at the exact expiry extends the old expiry.

## Target treasury allocation

The contract stops at the treasury Safe. How the Safe spends what it receives is policy. The Safe signers carry it out, and this contract does not enforce it. The published target is:

| Share | Use |
| --- | --- |
| 50% to 60% | Compute providers. Official Kompyutah servers in Phases 1 and 2, external node operators in Phase 4. |
| 20% to 25% | $KOMP stakers. Starts in Phase 3 through a separate contract, once recurring revenue is steady. |
| 10% to 15% | Partners and ecosystem integrations. |
| 5% to 10% | Protocol buffer or burn, managed from the Safe. |

The on-chain `burnBps` is optional and stays at 0 by default. A burn can come from the Safe instead.

## Contract spec

`price` starts at 100,000 KOMP, and the token uses 18 decimals. `MONTH` is 30 days. `PRICE_DELAY` is 48 hours. `BURN_BPS_DELAY` equals `PRICE_DELAY`. `MAX_BURN_BPS` is 1000.

| Call | Effect |
| --- | --- |
| `subscribe(bytes32 accountId, uint8 months, uint256 maxPricePerMonth)` | Pulls `price * months` when `price` is at most the cap, burns `amount * burnBps / 10_000`, sends the rest of the balance to `treasury`, then sets the expiry |
| `proposePrice(uint256 newPrice)` | Owner stores a proposal that can be applied 48 hours later |
| `applyPrice()` | Owner sets `price` to the proposal after the delay |
| `cancelPrice()` | Owner drops a pending proposal |
| `proposeBurnBps(uint16 newBurnBps)` | Owner stores a burn share, from 0 through 1000, that can be applied 48 hours later |
| `executeBurnBps()` | Owner sets `burnBps` to the proposal after the delay |
| `cancelBurnBps()` | Owner drops a pending burn share proposal |
| `expiresAt(bytes32 accountId)` | Expiry timestamp, or 0 when the id has never been paid |
| `price()` | Current price per month |
| `burnBps()` | Share of each payment that is burned, in basis points |
| `proposedBurnBps()` | Proposed burn share. A proposal of `0` is valid. A nonzero `burnBpsEffectiveAt()` is the pending indicator |
| `burnBpsEffectiveAt()` | Time the pending burn share can be applied, or 0 when none is pending |
| `treasury()` | Address that receives everything that is not burned |
| `owner()` | Address that can change the price and the burn share |

| Revert | When |
| --- | --- |
| `ZeroMonths` | `months` is 0 |
| `PriceAboveMax` | `price` is above `maxPricePerMonth` |
| `InvalidToken` | The token address has no code |
| `InvalidTreasury` | The treasury is the zero address |
| `BurnBpsAboveMax` | The constructor or `proposeBurnBps` gets a burn share above 1000 |
| `FeeOnTransfer` | The contract received a different amount than it pulled |
| `BurnFailed` | `burn` reverted, returned false, returned something other than empty or a bool, or did not lower the balance by the burn share |
| `HoldsTokens` | The contract balance is not 0 after the treasury transfer |
| `PriceOutOfBounds` | The proposal is 0, below half the current price, or above double it |
| `PriceNotReady` | `applyPrice` is called before the 48 hours have passed |
| `BurnBpsNotReady` | `executeBurnBps` is called before the 48 hours have passed |
| `NoProposal` | `applyPrice`, `cancelPrice`, `executeBurnBps`, or `cancelBurnBps` is called with nothing pending |
| `RenounceDisabled` | The owner calls `renounceOwnership` |

`Subscribed(accountId, payer, months, amount, burned, toTreasury, newExpiry)` fires on a payment. `amount` is the price charged. `burned` plus `toTreasury` equals `amount` plus any tokens the contract already held. `PriceProposed(newPrice, effectiveAt)` fires on a proposal. `PriceChanged(oldPrice, newPrice)` fires when the proposal is applied. `BurnBpsProposed(newBurnBps, effectiveAt)` fires on a burn share proposal. `BurnBpsChanged(oldBurnBps, newBurnBps)` fires when the proposal is executed.

## Local dev

Foundry is pinned to 1.10.1 in `mise.toml`. Solidity is 0.8.28.

```bash
mise x foundry@1.10.1 -- forge build
mise x foundry@1.10.1 -- forge test
mise x foundry@1.10.1 -- forge fmt
```

`forge test` skips the fork test when `ROBINHOOD_RPC_URL` is empty.

Set that variable to an RPC endpoint, then start a local fork:

```bash
mise x foundry@1.10.1 -- anvil --fork-url "$ROBINHOOD_RPC_URL"
```

## Deploy

`script/Deploy.s.sol` reads these environment variables and holds no key or address. Pass the signer on the command line, for example with `--account` or `--ledger`.

| Variable | Value |
| --- | --- |
| `KOMP_TOKEN` | KOMP token address |
| `KOMP_TREASURY_SAFE` | Treasury address |
| `KOMP_OWNER_SAFE` | First owner |
| `KOMP_BURN_BPS` | Optional. Burn share in basis points, 0 through 1000. Defaults to 0. |

For Phase 1, leave `KOMP_BURN_BPS` unset or set it to 0, so the treasury receives 100% of each payment. Set both `KOMP_TREASURY_SAFE` and `KOMP_OWNER_SAFE` to the same 2-of-3 Safe multisig. They are separate variables so a later deployment can use two Safes. On a live contract the owner can move to another address with the two-step transfer, and the treasury is fixed.

```bash
mise x foundry@1.10.1 -- forge script script/Deploy.s.sol --rpc-url "$ROBINHOOD_RPC_URL" --account deployer --broadcast
```

## Verification

Run the checks from the repository root.

```bash
mise x foundry@1.10.1 -- forge test
mise x foundry@1.10.1 -- forge coverage
mise x foundry@1.10.1 -- slither .
./script/verify-halmos.sh
```

`forge test` includes the fuzz and the invariant runs. The fuzz uses 256 runs. Invariants use 64 runs at depth 15. Set `ROBINHOOD_RPC_URL` before `forge test` when the fork test should run.

Halmos 0.3.3 is installed with `uv` on Python 3.12. The install command and what a pass means are in `.cursor/skills/formal-verification/SKILL.md`.

## Security

A successful `subscribe` leaves the contract with a zero token balance. A short transfer reverts with `FeeOnTransfer`. `months` of 0 reverts with `ZeroMonths`. A price above the payer's cap reverts with `PriceAboveMax`.

Tokens sent straight to the contract go to the treasury on the next successful `subscribe`, together with that payment. Only the payment is burned, never those tokens. The event amount is still the price that was charged. `HoldsTokens` reverts when the treasury transfer leaves a balance.

At least 90% of every payment goes to the treasury, and all of it at the default `burnBps` of 0. The treasury Safe holds the revenue. The owner can change the price only inside the half-to-double band, after 48 hours. The owner can change the burn share only from 0% through 10%, after 48 hours. The owner cannot withdraw tokens from the contract, cannot change the treasury, and cannot upgrade the contract. The owner Safe and the treasury Safe are trust assumptions. [SECURITY.md](SECURITY.md) says how to report a vulnerability. The token itself is out of scope.

## License

komppay is dual licensed. You may use it under either license.

- [MIT License](LICENSE-MIT)
- [Apache License 2.0](LICENSE-APACHE)

`LICENSE-MIT` names the copyright holder as Kompyutah, 2026. `LICENSE-APACHE` is the Apache License 2.0 text.
