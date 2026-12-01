#!/usr/bin/env bash
# Verify the live Artemis contracts on Sourcify. Constructor args are read from each
# contract's deployment transaction (input minus the locally compiled creation code),
# so they cannot drift from what is actually deployed. Upstream UniPerp is not submitted.
# Usage: scripts/verify-sources.sh [unichain|lasna|all]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/contracts"

RPC=https://sepolia.unichain.org
LASNA=https://lasna-rpc.rnk.dev
OWNER=0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d
USDC=0xFc5699215c669d859B7BCF384e10adf8A17081dE

ver() {
  local chain=$1 rpc=$2 addr=$3 contract=$4 artifact=$5 tx=$6 args=${7:-} profile=default
  case "$contract" in src-reactive/*) profile=reactive ;; esac
  if [ -n "$tx" ]; then
    args=$(python3 - "$rpc" "$tx" "$artifact" <<'PY'
import json,subprocess,sys
rpc,tx,art=sys.argv[1:4]
inp=json.loads(subprocess.check_output(['cast','tx',tx,'--json','--rpc-url',rpc]))['input']
code=json.load(open(art))['bytecode']['object'].replace('0x','')
i=inp.find('0x'+code) if inp.startswith('0x'+code) else inp.find(code)
if i<0: sys.exit('creation code not found in tx input (artifact stale? run forge build)')
print('0x'+inp[i+len(code):])
PY
) || { echo "--- $contract ($addr): $args"; return 1; }
  fi
  echo "--- $contract ($addr) chain $chain ---"
  FOUNDRY_PROFILE=$profile forge verify-contract --verifier sourcify --chain-id "$chain" \
    "$addr" "$contract" --constructor-args "$args" 2>&1 | tail -4
}

case "${1:-}" in
  ""|all|unichain)
    ver 1301 "$RPC" 0xa0Cee2ae27e944Fe4D7fbDeC01E0bef55F5E7b68 src/UniPerpVenue.sol:UniPerpVenue out/UniPerpVenue.sol/UniPerpVenue.json 0x527b3215d59a78be53dbbb9c2e6d6eb89457e594aa8a3aae552bb2255dad3f5b
    ver 1301 "$RPC" 0xbA48e32c771590143d9E46E86a92e3396b2f2C61 src/UniPerpHedgeAdapter.sol:UniPerpHedgeAdapter out/UniPerpHedgeAdapter.sol/UniPerpHedgeAdapter.json 0x4a205ecd63faf060b3e1d3b2b6e7d16ea40346c8fa5520a88565bfa53558a2cc
    # NOTE: live hook = HEAD minus WrongSignal (built from 486a499); verifies only with that source, otherwise "creation code not found".
    ver 1301 "$RPC" 0x1d6EB0C54358823baDBaD71A4F6cA840F1B50040 src/ArtemisHook.sol:ArtemisHook out/ArtemisHook.sol/ArtemisHook.json 0x50f9ef3d49a23f98f754ac835699640e6e9422b7e1ce1d9da53a8e18026fedb1
    ver 1301 "$RPC" 0x3867317b236d8162Eaf5f731208f544549B20920 src/ArtemisVault.sol:ArtemisVault out/ArtemisVault.sol/ArtemisVault.json 0x8854edbfccae7bf1221198a733a1eb254b7985b18c4fab9759138b642f7dcb35
    ver 1301 "$RPC" 0xb99cA4BC0AA34850D4184F5E0122b49f406402C6 src/uniperp/UniPerpPriceSource.sol:UniPerpPriceSource out/UniPerpPriceSource.sol/UniPerpPriceSource.json 0x0857608bbf216a960f892e66ac45100a9d582f3ca192253bb7cfe4d32acc9391
    ver 1301 "$RPC" 0x8a1665889D026914Ec1aA9b1E6Cf481A15446625 src/EpochSettlement.sol:EpochSettlement out/EpochSettlement.sol/EpochSettlement.json 0xaf41e48227b2f4b583990b0e773c4838af5974ad0348e2203b137a8bacbdfe63
    # creation tx 0xece3535e… (broadcast receipt); constructor is (usdc, owner) per DeployArtemis.s.sol
    ver 1301 "$RPC" 0xAC061839e7660b843B83836156146B01942d2B50 src/UnderwriterVault.sol:UnderwriterVault "" "" "$(cast abi-encode 'f(address,address)' "$USDC" "$OWNER")"
    ver 1301 "$RPC" 0x0E9c9D1d2377A0820DE372537640c864e96d00b9 src-reactive/ArtemisCallback.sol:ArtemisCallback out-reactive/ArtemisCallback.sol/ArtemisCallback.json 0x0bc6cf32af7884ad1a417ec0e2fd8597f71b669a0631989d4c705d5be865ba7b
    ;;
esac
case "${1:-}" in
  ""|all|lasna)
    ver 5318007 "$LASNA" 0x4581BCE8F0BF0593900237Ad4Ac71113559210C7 src-reactive/ArtemisReactive.sol:ArtemisReactive out-reactive/ArtemisReactive.sol/ArtemisReactive.json 0xbdbb64a36005c69eceee20b17328488eb2222f96f26bad1f442a06800d4023a8
    ;;
esac
case "${1:-}" in ""|all|unichain|lasna) ;; *) echo "usage: $0 [unichain|lasna|all]" >&2; exit 1 ;; esac
