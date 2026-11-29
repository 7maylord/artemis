#!/usr/bin/env bash
# Read-only fork simulation against the active manifest; no signing keys needed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/deployments/uniperp-artemis-owned-unichain-sepolia.json"
export RUN_UNIPERP_FORK_TEST=true
export UNICHAIN_SEPOLIA_RPC_URL=${UNICHAIN_SEPOLIA_RPC_URL:-$(jq -er '.rpcUrl' "$MANIFEST")}
export UNIPERP_ROUTER=$(jq -er '.core.PerpsRouter' "$MANIFEST")
export UNIPERP_PM=$(jq -er '.core.PositionManager' "$MANIFEST")
export UNIPERP_MARGIN=$(jq -er '.core.MarginAccount' "$MANIFEST")
export UNIPERP_ORACLE=$(jq -er '.core.FundingOracle' "$MANIFEST")
export UNIPERP_HOOK=$(jq -er '.core.PerpsHook' "$MANIFEST")
export UNIPERP_USDC=$(jq -er '.tokens.USDC.address' "$MANIFEST")
export UNIPERP_VETH=$(jq -er '.tokens.VETH.address' "$MANIFEST")
export CHAINLINK_ETH_USD=$(jq -er '.market.chainlinkEthUsdFeed' "$MANIFEST")
cd "$ROOT/contracts"
forge test --match-contract UniPerpFeasibilityForkTest -vv
