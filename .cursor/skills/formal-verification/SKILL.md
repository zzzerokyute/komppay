---
name: formal-verification
description: Re-runs the Halmos checks for KompPay payments, the burn and treasury split, the price band, and expiry. Use when changing subscribe, burn, proposeBurnBps, executeBurnBps, proposePrice, applyPrice, or the expiry math, or when asked for a symbolic check.
disable-model-invocation: true
---

# Formal verification

## Rerun the checks

From the repository root, run:

```bash
script/verify-halmos.sh
```

The script builds with the `halmos` Foundry profile and runs every `check_` function on `KompPayHalmosTest`.

Foundry 1.10.1 comes from `mise`. Halmos 0.3.3 is a `uv` tool on Python 3.12. If `halmos` is not on your path, install that version:

```bash
mise x uv@0.13.15 -- uv tool install --python 3.12 'halmos==0.3.3'
```

Extra arguments go to `halmos`.

### Linux on arm64

`yices-solver`, the default solver, has no Linux arm64 wheel, and `z3-solver` 4.12.6.0 does not build there. Install Halmos without yices and with a newer z3, then run the checks with z3 and no assertion timeout:

```bash
printf "yices-solver; sys_platform == 'never'\nz3-solver>=4.13\n" >halmos-overrides.txt
mise x uv@0.13.15 -- uv tool install --python 3.12 --overrides halmos-overrides.txt 'halmos==0.3.3'
script/verify-halmos.sh --solver z3 --solver-timeout-assertion 0
```

On the Ubuntu VM every check passed this way. `check_splitTwoPayments` took 655 seconds. At the default 60-second assertion timeout it reports `TIMEOUT` with z3 and with cvc5.

## What a pass means

`check_splitTwoPayments` takes symbolic month counts and a symbolic account id. It makes two payments at a burn share of 500. A pass means the second expiry is later than the first, the contract token balance is 0, the supply drop plus the treasury balance equals the sum of the two prices, and the supply drop is 5% of that sum.

`check_anyBurnBpsSplitsOnePayment` takes a symbolic burn share, sets it through `proposeBurnBps`, a 48-hour warp, and `executeBurnBps`, and makes one payment. A pass means that for every share from 0 through 1000, the burn is `price * burnBps / 10_000`, it is at most 10% of the price, the burn plus the treasury balance equals the price, and the contract token balance is 0.

`check_proposeBurnBpsCap` takes a symbolic burn share. A pass means a share above 1000 reverts and leaves no proposal, any other share is stored as the proposal, and `burnBps` does not change either way.

`check_executeBurnBpsWaits` proposes a symbolic share and warps a symbolic wait. A pass means `executeBurnBps` reverts and leaves `burnBps` unchanged when the wait is under 48 hours, and sets `burnBps` to the proposal and clears it otherwise.

`check_applyKeepsExpiry` applies an in-band price after the delay. A pass means the stored price is the proposed price and the expiry from the earlier payment is unchanged.

`check_rejectOutOfBand` proposes a price outside the band, including 0. A pass means the call reverts and both the price and the pending proposal stay as they were.

A month count of 0 returns before `subscribe`. That path is not a counterexample. The token in these checks is a small contract written for Halmos.

## Why the profile exists

The default Foundry profile links test deployments through a cheatcode Halmos does not run. The `halmos` profile turns that linking off. Build output goes under `cache/`, which git ignores.
