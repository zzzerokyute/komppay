---
name: formal-verification
description: Re-runs the Halmos checks that two KompPay payments burn or send the summed price to the dead address and move expiry forward. Use when changing subscribe, the burn path, the dead-address path, or the expiry math, or when asked for a symbolic check.
disable-model-invocation: true
---

# Formal verification

## Rerun the checks

From the repository root, run:

```bash
script/verify-halmos.sh
```

The script builds with the `halmos` Foundry profile and runs `check_burnTwoPayments` and `check_deadTwoPayments`.

Foundry 1.10.1 comes from `mise`. Halmos 0.3.3 is a `uv` tool on Python 3.12. If `halmos` is not on your path, install that version:

```bash
mise x uv@0.13.15 -- uv tool install --python 3.12 'halmos==0.3.3'
```

## What a pass means

Both checks take symbolic month counts and a symbolic account id. Each makes two payments.

A pass means all of the following.

- The second expiry is later than the first.
- The contract token balance is 0.
- On the burnable token, the supply drop equals the sum of the two prices.
- On the token with no `burn`, the dead address balance rises by that same sum.

A month count of 0 reverts. That path is not a counterexample. The token in these checks is a small contract written for Halmos.

## Why the profile exists

The default Foundry profile links test deployments through a cheatcode Halmos does not run. The `halmos` profile turns that linking off. Build output goes under `cache/`, which git ignores.
