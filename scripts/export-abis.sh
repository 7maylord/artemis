#!/usr/bin/env bash
# Export current ABIs from Foundry artifacts into deployments/abis/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/contracts"

forge build >/dev/null 2>&1
FOUNDRY_PROFILE=reactive forge build >/dev/null 2>&1

OUT="$ROOT/deployments/abis"
mkdir -p "$OUT"

# name:artifact-file:profile-out-dir
CONTRACTS=(
  "ArtemisVault:ArtemisVault.sol:out"
  "ArtemisHook:ArtemisHook.sol:out"
  "UniPerpHedgeAdapter:UniPerpHedgeAdapter.sol:out"
  "UniPerpVenue:UniPerpVenue.sol:out"
  "UnderwriterVault:UnderwriterVault.sol:out"
  "EpochSettlement:EpochSettlement.sol:out"
  "UniPerpPriceSource:UniPerpPriceSource.sol:out"
  "ChainlinkPriceAdapter:ChainlinkPriceAdapter.sol:out"
  "ArtemisReactive:ArtemisReactive.sol:out-reactive"
  "ArtemisCallback:ArtemisCallback.sol:out-reactive"
)

for entry in "${CONTRACTS[@]}"; do
  IFS=: read -r name file dir <<<"$entry"
  artifact="$dir/$file/$name.json"
  if [ ! -f "$artifact" ]; then
    echo "missing artifact: $artifact" >&2
    exit 1
  fi
  jq '.abi' "$artifact" > "$OUT/$name.json"
done

# Minimal manifest: contract -> deployed address from the active manifests.
python3 - "$ROOT" "${CONTRACTS[@]}" <<'PY'
import json, sys
root = sys.argv[1]
names = [entry.split(":")[0] for entry in sys.argv[2:]]
live = json.load(open(f"{root}/deployments/artemis-unichain-sepolia.json"))
omni = json.load(open(f"{root}/deployments/reactive-omni-lasna-sepolia.json"))
manifest = {
    "abis": names,
    "liveContracts": live["contracts"],
    "reactive": {
        "reactive": omni["automation"]["artemisReactive"],
        "callback": omni["destination"]["artemisCallback"],
    },
}
with open(f"{root}/deployments/abis/manifest.json", "w") as f:
    json.dump(manifest, f, indent=2)
PY

echo "Exported ${#CONTRACTS[@]} ABIs to $OUT"
