#!/usr/bin/env bash
# Exit on error, undefined var, and fail on pipe errors
set -euo pipefail

# Run the IdleLiquidityHookEnterprise integration test.
# Usage options:
# 1) Export the env vars then run this script:
#    export IDLE_LIQUIDITY_HOOK_ADDRESS=0x...
#    export POOL_MANAGER_ADDRESS=0x...
#    export OWNER_ADDRESS=0x...
#    export TOKEN0_ADDRESS=0x...
#    export TOKEN1_ADDRESS=0x...
#    ./scripts/run-integration.sh
#
# 2) Or run inline:
#    IDLE_LIQUIDITY_HOOK_ADDRESS=0x... POOL_MANAGER_ADDRESS=0x... OWNER_ADDRESS=0x... \
#      TOKEN0_ADDRESS=0x... TOKEN1_ADDRESS=0x... RUN_INTEGRATION=true \
#      ./scripts/run-integration.sh
#
# 3) Or provide a .env file (simple KEY=VALUE lines) as the first arg or
#    place a .env in the repo root. Example:
#      ./scripts/run-integration.sh path/to/.env

# Load env file if provided as first arg, otherwise attempt to load ./.env
ENVFILE="${1:-.env}"
if [ -f "$ENVFILE" ]; then
  echo "Loading environment variables from $ENVFILE"
  set -o allexport
  # shellcheck disable=SC1090
  source "$ENVFILE"
  set +o allexport
fi
#
# 3) Provide a .env file containing the variables (simple key=value lines):
#    ./scripts/run-integration.sh .env
#    Or pass a custom path: ./scripts/run-integration.sh path/to/my.env

# If an env file path is provided as the first arg, or a .env exists, load it.
# Usage: ./scripts/run-integration.sh [env-file-path]
ENVFILE="${1:-.env}"
if [ -f "$ENVFILE" ]; then
  echo "Loading environment variables from $ENVFILE"
  set -o allexport
  # shellcheck disable=SC1090
  source "$ENVFILE"
  set +o allexport
fi

# Allow running inline with envOr fallback; require the key ones explicitly
: ${IDLE_LIQUIDITY_HOOK_ADDRESS:?
  "Please set IDLE_LIQUIDITY_HOOK_ADDRESS (export or inline)"}
: ${POOL_MANAGER_ADDRESS:?
  "Please set POOL_MANAGER_ADDRESS (export or inline)"}
: ${OWNER_ADDRESS:?
  "Please set OWNER_ADDRESS (export or inline)"}
: ${TOKEN0_ADDRESS:?
  "Please set TOKEN0_ADDRESS (export or inline)"}
: ${TOKEN1_ADDRESS:?
  "Please set TOKEN1_ADDRESS (export or inline)"}

export RUN_INTEGRATION=true

# Run only the suite for the hook test (more verbose)
forge test --match-path test/IdleLiquidityHookEnterprise.t.sol -vv
