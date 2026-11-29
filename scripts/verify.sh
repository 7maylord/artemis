#!/usr/bin/env bash
# Reproducible verification for Artemis. Fork test is opt-in because it needs RPC.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/../contracts"

echo "== v4 contracts (solc 0.8.26) =="
forge build
forge fmt --check
FOUNDRY_PROFILE=reactive forge build
forge test

echo "== Reactive Omni contracts (solc 0.8.29) =="
FOUNDRY_PROFILE=reactive forge build
FOUNDRY_PROFILE=reactive forge fmt --check
FOUNDRY_PROFILE=reactive forge test

echo "== frontend =="
cd "$SCRIPT_DIR/../frontend"
pnpm typecheck
pnpm lint
pnpm build
# Requires `pnpm exec playwright install chromium` once per machine.
pnpm test:e2e
cd "$SCRIPT_DIR/../contracts"

if [ "${RUN_UNIPERP_FORK_TEST:-false}" = "true" ] || [ "${RELEASE_GATE:-false}" = "true" ]; then
  echo "== UniPerp live-fork simulation (NOT live evidence) =="
  bash "$SCRIPT_DIR/verify-current-venue.sh"
else
  echo "== fork test skipped (set RUN_UNIPERP_FORK_TEST=true to run) =="
fi
