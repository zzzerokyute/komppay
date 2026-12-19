#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

export FOUNDRY_PROFILE=halmos

exec mise x foundry@1.10.1 -- halmos \
    --contract KompPayHalmosTest \
    --function check_ \
    --forge-build-out cache/halmos-out \
    --statistics \
    --no-status \
    "$@"
