#!/usr/bin/env bash
# Verify deployed sources on Sourcify where supported.
# Only the Artemis contracts are submitted; upstream venues are pinned separately.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/contracts"

RPC=https://sepolia.unichain.org
LASNA=https://lasna-rpc.rnk.dev
USDC=0xf8462DD6FE30589dAedbDb12BF7217Fdc9E3ab2A
VETH=0xdcAd467D68c2FCc4726dd48570dBE1A87153B1DE
POOL_MANAGER=0x00B036B58a818B1BC34d502D3fE730Db729e62AC
STATE_VIEW=0xc199f1072a74d4e905aba1a84d9a45e2546b6222
UNIPERP_ROUTER=0xaAe00caB6cEE1FDD883E98dDc86F9B9fdf1483d9
UNIPERP_PM=0xB58B8A58bc1Eb4C7fa1A2F50E49d363fE6014d8e
UNIPERP_MARGIN=0x2C7DeD967744fE02865a464EAA708e57b460af50
UNIPERP_ORACLE=0x0Ba755f3376aAc709b5DAeDF997019F69F5D2c9E
UNIPERP_HOOK=0xFe66Ae40cec317ec314cD6865fe23D79281e9Ac8
UNIPERP_POOL_ID=0xe3c55e0cb8d14c08bf34b288ded631d8d6e31a5e9c36cc2c66b05976281c2bae
CALLBACK_PROXY=0x775c9B990ADe401060B78D0e98684eEf8d2466C1
OWNER=0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d

VENUE=0xcdec0ee8453de24ed927297bb25b577c82e37d45
ADAPTER=0x4458a9C41dB53c2FC1EAfCCF0656c0C151D3a3cc
HOOK=0x92A90943bD4f19005454153BCDC808620c2D4040
VAULT=0x30c693bc41b07c50965821089958938e93f34958
UNDERWRITER=0x43E300Ee9F73aE6fAA821c6f36Dc96b5BDcECCe8
PRICE_SOURCE=0x71d366b7218d69043775c212df716927a8e37680
SETTLEMENT=0x8F668D1fDd38694880da36B0A7924352a107b8b9
REACTIVE=0x38977CF2979F5040b5Cc660812E1fAF802E15ADc
CALLBACK=0x22847d2009eC639F821f59C6B4dc8F3171a77AF4

enc() { cast abi-encode "$@"; }
ver() {
  local chain=$1 rpc=$2 addr=$3 contract=$4 args=$5
  local profile=default
  case "$contract" in src-reactive/*) profile=reactive ;; esac
  echo "--- $contract ($addr) chain $chain ---"
  if [ -n "$args" ]; then
    FOUNDRY_PROFILE=$profile forge verify-contract --verifier sourcify --chain-id "$chain" \
      "$addr" "$contract" --constructor-args "$args" 2>&1 | tail -4
  else
    FOUNDRY_PROFILE=$profile forge verify-contract --verifier sourcify --chain-id "$chain" \
      "$addr" "$contract" 2>&1 | tail -4
  fi
}

case $1 in
  $( [ -z "${1:-}" ] && echo "" )|all|unichain)
    key=$(python3 - "$USDC" "$VETH" "$UNIPERP_HOOK" <<'PY'
import sys
a,b,h=sys.argv[1:4]
c0,c1=(a,b) if a.lower()<b.lower() else (b,a)
print(f"({c0},{c1},3000,60,{h})")
PY
)
    keyenc=$(cast abi-encode "f((address,address,uint24,int24,address))" "$key")
    ver 1301 "$RPC" "$VENUE" src/UniPerpVenue.sol:UniPerpVenue "$(enc 'f(address,address,address,address,address,address,address,(address,address,uint24,int24,address),uint256)' "$USDC" "$UNIPERP_ROUTER" "$UNIPERP_PM" "$UNIPERP_MARGIN" "$UNIPERP_ORACLE" "$OWNER" "$OWNER" "$key" "$(python3 -c 'print(10**18)')")"
    marketId=$(python3 -c "print(int('$UNIPERP_POOL_ID',16))")
    ver 1301 "$RPC" "$ADAPTER" src/UniPerpHedgeAdapter.sol:UniPerpHedgeAdapter "$(enc 'f(address,address,uint256,address,address,address)' "$USDC" "$VENUE" "$marketId" "$OWNER" "$OWNER" "$OWNER")"
    ver 1301 "$RPC" "$HOOK" src/ArtemisHook.sol:ArtemisHook "$(enc 'f(address,address,address,address)' "$POOL_MANAGER" "$STATE_VIEW" "$OWNER" "$OWNER")"
    ver 1301 "$RPC" "$VAULT" src/ArtemisVault.sol:ArtemisVault "$(enc 'f(address,address,address,address)' "$USDC" "$ADAPTER" "$HOOK" "$OWNER")"
    ver 1301 "$RPC" "$UNDERWRITER" src/UnderwriterVault.sol:UnderwriterVault "$(enc 'f(address,address)' "$USDC" "$OWNER")"
    ver 1301 "$RPC" "$PRICE_SOURCE" src/uniperp/UniPerpPriceSource.sol:UniPerpPriceSource "$(enc 'f(address,bytes32)' "$UNIPERP_ORACLE" "$UNIPERP_POOL_ID")"
    ver 1301 "$RPC" "$SETTLEMENT" src/EpochSettlement.sol:EpochSettlement "$(enc 'f(address,address,address,address,address)' "$VAULT" "$ADAPTER" "$UNDERWRITER" "$PRICE_SOURCE" "$OWNER")"
    ver 1301 "$RPC" "$CALLBACK" src-reactive/ArtemisCallback.sol:ArtemisCallback "$(enc 'f(address,address,address,address,address)' "$CALLBACK_PROXY" "$REACTIVE" "$ADAPTER" "$VAULT" "$HOOK")"
    ;;
  lasna)
    ver 5318007 "$LASNA" "$REACTIVE" src-reactive/ArtemisReactive.sol:ArtemisReactive "$(enc 'f(uint256,address,address,uint256,uint64)' 1301 "$HOOK" "$ADAPTER" 1301 1)"
    ;;
  *)
    echo "usage: $0 [unichain|lasna|all]" >&2
    exit 1
    ;;
esac
