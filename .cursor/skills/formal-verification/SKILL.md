---
name: formal-verification
description: Re-runs the Halmos checks for KompPay payments, the price band, and expiry. Use when changing subscribe, burn, proposePrice, applyPrice, or the expiry math, or when asked for a symbolic check.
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

## What a pass means

`check_burnTwoPayments` takes symbolic month counts and a symbolic account id. It makes two payments. A pass means the second expiry is later than the first, the contract token balance is 0, and the supply drop equals the sum of the two prices.

`check_applyKeepsExpiry` applies an in-band price after the delay. A pass means the stored price is the proposed price and the expiry from the earlier payment is unchanged.

`check_rejectOutOfBand` proposes a price outside the band, including 0. A pass means the call reverts and both the price and the pending proposal stay as they were.

A month count of 0 returns before `subscribe`. That path is not a counterexample. The token in these checks is a small contract written for Halmos.

## Why the profile exists

The default Foundry profile links test deployments through a cheatcode Halmos does not run. The `halmos` profile turns that linking off. Build output goes under `cache/`, which git ignores.
