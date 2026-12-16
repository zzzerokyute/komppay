<div align="center">

<img src="assets/banner.svg" alt="komppay. paid months, burned in komp." width="100%" />

![License: MIT OR Apache-2.0](https://img.shields.io/badge/License-MIT_OR_Apache--2.0-blue?style=flat-square)
![solc 0.8.28](https://img.shields.io/badge/solc-0.8.28-363636?style=flat-square)
![Foundry 1.10.1](https://img.shields.io/badge/Foundry-1.10.1-FFDB1C?style=flat-square)

# komppay

<p>
  <b>Paid months, burned in KOMP.</b> One contract sells months for a price the owner sets by hand, and burns every token it receives.
</p>

</div>

---

## What it is

komppay is one contract. The bytecode stays as deployed. There is no withdraw function. The owner, set in the constructor, can change the monthly price and cannot change anything else.

A payer calls `subscribe` with an account id, a month count, and the most they will pay per month. The stored price starts at 100,000 KOMP. The call reverts when the stored price is above that cap. The contract pulls the stored price times the month count and burns it with `burn(uint256)`, along with any tokens already held. The account id's expiry then moves forward by 30 days for each month. Months already paid keep their expiry when the price changes.

The owner proposes a new price, waits 48 hours, and then applies it. The new price has to be from half the current price through double the current price, and it cannot be 0. A second proposal replaces the pending one and starts the 48 hours again. The owner can cancel a pending proposal. Ownership moves in two steps, and the owner cannot renounce it.

Anyone can pay for any account id, including the zero id. The id is an opaque 32-byte value. The contract stores no personal data.

## How it works

```mermaid
flowchart LR
  Payer["Payer"] --> Cap["Require price at or under the cap"]
  Cap --> Pull["Pull the price"]
  Pull --> Fee["Require the full amount"]
  Fee --> Burn["Burn with burn"]
  Burn --> Empty["Require a zero balance"]
  Empty --> Expiry["Extend expiry"]
```

The token and the first owner are chosen when the contract is deployed. `subscribe` writes the new expiry after the burn. A reentrant `subscribe` reverts.

When the account is still current, new months are added to the old expiry. When the old expiry is already past, the new months start at the current time. A purchase at the exact expiry extends the old expiry.

## Contract spec

`price` starts at 100,000 KOMP, and the token uses 18 decimals. `MONTH` is 30 days. `PRICE_DELAY` is 48 hours.

| Call | Effect |
| --- | --- |
| `subscribe(bytes32 accountId, uint8 months, uint256 maxPricePerMonth)` | Pulls `price * months` when `price` is at most the cap, burns that payment and any tokens already held, then sets the expiry |
| `proposePrice(uint256 newPrice)` | Owner stores a proposal that can be applied 48 hours later |
| `applyPrice()` | Owner sets `price` to the proposal after the delay |
| `cancelPrice()` | Owner drops a pending proposal |
| `expiresAt(bytes32 accountId)` | Expiry timestamp, or 0 when the id has never been paid |
| `price()` | Current price per month |
| `owner()` | Address that can propose, apply, and cancel a price |

| Revert | When |
| --- | --- |
| `ZeroMonths` | `months` is 0 |
| `PriceAboveMax` | `price` is above `maxPricePerMonth` |
| `InvalidToken` | The token address has no code |
| `FeeOnTransfer` | The contract received a different amount than it pulled |
| `BurnFailed` | `burn` reverted, returned false, or returned something other than empty or a bool |
| `HoldsTokens` | The contract balance is not 0 after the burn |
| `PriceOutOfBounds` | The proposal is 0, below half the current price, or above double it |
| `PriceNotReady` | `applyPrice` is called before the 48 hours have passed |
| `NoProposal` | `applyPrice` or `cancelPrice` is called with nothing pending |
| `RenounceDisabled` | The owner calls `renounceOwnership` |

`Subscribed(accountId, payer, months, amount, newExpiry)` fires on a payment. `PriceProposed(newPrice, effectiveAt)` fires on a proposal. `PriceChanged(oldPrice, newPrice)` fires when the proposal is applied.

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

This repository has no deploy script.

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

Tokens sent straight to the contract burn on the next successful `subscribe`, together with that payment. The event amount is still the price that was charged. `HoldsTokens` reverts when the burn leaves a balance.

The owner can change only the price, and only inside the half-to-double band, after 48 hours. The owner cannot withdraw tokens and cannot upgrade the contract. That key is a trust assumption. [SECURITY.md](SECURITY.md) says how to report a vulnerability. The token itself is out of scope.

## License

komppay is dual licensed. You may use it under either license.

- [MIT License](LICENSE-MIT)
- [Apache License 2.0](LICENSE-APACHE)

`LICENSE-MIT` names the copyright holder as Kompyutah, 2026. `LICENSE-APACHE` is the Apache License 2.0 text.
