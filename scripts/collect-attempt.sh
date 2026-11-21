#!/usr/bin/env bash
# Collect chain facts for one hedge attempt from its three transaction hashes.
# Usage: collect-attempt.sh <origin-tx> <lasna-react-tx> <callback-tx>
set -euo pipefail

if [ $# -ne 3 ]; then
  echo "usage: $0 <origin-tx> <lasna-react-tx> <callback-tx>" >&2
  exit 1
fi

ORIGIN=$1
REACT=$2
CALLBACK=$3
RPC=${UNICHAIN_SEPOLIA_RPC_URL:-https://sepolia.unichain.org}
LASNA=${LASNA_RPC_URL:-https://lasna-rpc.rnk.dev}

for cmd in cast jq; do
  command -v "$cmd" >/dev/null || { echo "missing: $cmd" >&2; exit 1; }
done

receipt() {
  local rpc=$1 hash=$2
  cast receipt "$hash" --rpc-url "$rpc" --json
}

origin_block=$(receipt "$RPC" "$ORIGIN" | jq -r '.blockNumber')
react_block=$(receipt "$LASNA" "$REACT" | jq -r '.blockNumber')
cb=$(receipt "$RPC" "$CALLBACK")
cb_block=$(echo "$cb" | jq -r '.blockNumber')
cb_gas=$(echo "$cb" | jq -r '.gasUsed')
cb_status=$(echo "$cb" | jq -r '.status')

ord() { printf '%d' "$1"; }

jq -n \
  --arg origin "$ORIGIN" \
  --arg react "$REACT" \
  --arg callback "$CALLBACK" \
  --arg originBlock "$(ord "$origin_block")" \
  --arg reactBlock "$(ord "$react_block")" \
  --arg callbackBlock "$(ord "$cb_block")" \
  --arg gas "$(ord "$cb_gas")" \
  --arg status "$cb_status" \
  '{
    originTx: $origin,
    lasnaReactTx: $react,
    callbackTx: $callback,
    originBlock: ($originBlock | tonumber),
    lasnaReactBlock: ($reactBlock | tonumber),
    callbackBlock: ($callbackBlock | tonumber),
    callbackGasUsed: ($gas | tonumber),
    callbackStatus: $status,
    note: "Cross-chain timestamps are not comparable; compare block positions and wall-clock observations separately."
  }'
