<div align="center">

<img src="assets/banner.svg" alt="komppay. paid months, burned in komp." width="100%" />

![License: MIT OR Apache-2.0](https://img.shields.io/badge/License-MIT_OR_Apache--2.0-blue?style=flat-square)
![solc 0.8.28](https://img.shields.io/badge/solc-0.8.28-363636?style=flat-square)
![Foundry 1.10.1](https://img.shields.io/badge/Foundry-1.10.1-FFDB1C?style=flat-square)

# komppay

<p>
  <b>Paid months, burned in KOMP.</b> One contract sells months for a fixed price and burns every token it receives.
</p>

</div>

---

## What it is

komppay is one contract. The bytecode stays as deployed. There is no admin key and no withdraw function.

A payer calls `subscribe` with an account id and a month count. The price is 100,000 KOMP per month. The contract pulls that amount from the payer. When the token can burn, the contract burns the payment and any tokens already held. When the token cannot burn, the contract sends that same balance to the dead address. The account id's expiry then moves forward by 30 days for each month.

Anyone can pay for any account id, including the zero id. The id is an opaque 32-byte value. The contract stores no personal data.

## How it works

```mermaid
flowchart LR
  Payer["Payer"] --> Pull["Pull the price"]
  Pull --> Fee["Require the full amount"]
  Fee --> Sink["Burn, or send to the dead address"]
  Sink --> Empty["Require a zero balance"]
  Empty --> Expiry["Extend expiry"]
```

The token is chosen when the contract is deployed. The constructor calls `burn(0)` on it. An empty return, or a 32-byte true, marks the token burnable. A revert, a false, or any other return leaves `burnable` false.

`subscribe` writes the new expiry after those token calls. A reentrant `subscribe` reverts.

When the account is still current, new months are added to the old expiry. When the old expiry is already past, the new months start at the current time. A purchase at the exact expiry extends the old expiry.

## Contract spec

`PRICE` is 100,000 KOMP, and the token uses 18 decimals. `MONTH` is 30 days. The dead address is `0x000000000000000000000000000000000000dEaD`.

| Call | Effect |
| --- | --- |
| `subscribe(bytes32 accountId, uint8 months)` | Pulls `PRICE * months`, burns or sends the payment and any tokens already held, then sets the expiry |
| `expiresAt(bytes32 accountId)` | Expiry timestamp, or 0 when the id has never been paid |
| `token()` | Token set at deploy |
| `burnable()` | True when the constructor's burn probe succeeded |
| `PRICE()` | 100,000 KOMP |
| `MONTH()` | 30 days |

| Revert | When |
| --- | --- |
| `ZeroMonths` | `months` is 0 |
| `InvalidToken` | The token address has no code |
| `FeeOnTransfer` | The contract received a different amount than it pulled |
| `BurnFailed` | A burnable token's `burn` reverted or returned false |
| `HoldsTokens` | The contract balance is not 0 after the burn or the send |

The event is `Subscribed(accountId, payer, months, amount, newExpiry)`.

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

A successful `subscribe` leaves the contract with a zero token balance. A short transfer reverts with `FeeOnTransfer`. `months` of 0 reverts with `ZeroMonths`.

Tokens sent straight to the contract are burned, or sent to the dead address, on the next successful `subscribe`, together with that payment. The event amount is still the price. `HoldsTokens` reverts when that sink leaves a balance.

Report a vulnerability in this contract the way [SECURITY.md](SECURITY.md) describes. The token itself is out of scope.

## License

komppay is dual licensed. You may use it under either license.

- [MIT License](LICENSE-MIT)
- [Apache License 2.0](LICENSE-APACHE)

`LICENSE-MIT` names the copyright holder as Kompyutah, 2026. `LICENSE-APACHE` is the Apache License 2.0 text.
