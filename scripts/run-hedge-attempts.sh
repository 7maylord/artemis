#!/usr/bin/env bash
# Drive N hedge attempts through the live Omni loop and record each round trip.
# Usage: N=10 ./scripts/run-hedge-attempts.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONTRACTS="$ROOT/contracts"
cd "$CONTRACTS"
set -a
source "$CONTRACTS/.env"
set +a

RPC=https://sepolia.unichain.org
HOOK=${ARTEMIS_HOOK:-0x92A90943bD4f19005454153BCDC808620c2D4040}
ADAPTER=${ARTEMIS_ADAPTER:-0x4458a9C41dB53c2FC1EAfCCF0656c0C151D3a3cc}
N=${N:-10}
OUT="$ROOT/deployments/evidence-attempts.csv"

if [ ! -f "$OUT" ]; then
  echo "attempt,requestId,originTx,confirmedWad,latchCleared,at" > "$OUT"
fi

ensure_no_debt() {
  local debt
  debt=$(cast call 0x8888888888888888888888888888888888888888 "debt(address)(uint256)" "$REACTIVE" --rpc-url https://lasna-rpc.rnk.dev 2>/dev/null || echo 0x0)
  if [ "$debt" != "0x0" ] && [ "$debt" != "0" ]; then
    echo "clearing reactive debt $debt via SYSTEM.depositTo" >&2
    # depositTo settles debt first and credits reserves; a plain transfer does not.
    cast send 0x8888888888888888888888888888888888888888 "depositTo(address)" "$REACTIVE" \
      --value 0.05ether --rpc-url https://lasna-rpc.rnk.dev --private-key "$PRIVATE_KEY" >/dev/null 2>&1
    sleep 5
  fi
}

REACTIVE=0xdd552b4db4007d4973adc12a46928ef5bc411c5d

wait_for_latch() {
  local deadline=$(( $(date +%s) + 2400 ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    if [ "$(cast call "$HOOK" "requestOutstanding()(bool)" --rpc-url "$RPC" 2>/dev/null)" = "false" ]; then
      return 0
    fi
    sleep 30
  done
  return 1
}

attempt() {
  local n=$1
  ensure_no_debt
  if ! wait_for_latch; then
    echo "attempt $n: latch never cleared" >&2
    return 1
  fi
  local before_id
  before_id=$(cast call "$HOOK" "nextRequestId()(uint64)" --rpc-url "$RPC")

  local reverse=false
  if [ $(( n % 2 )) -eq 0 ]; then reverse=true; fi

  ARTEMIS_HOOK="$HOOK" REVERSE_SWAP="$reverse" REVERSE_USDC=100000000 \
    forge script script-artemis/TriggerOmniSignal.s.sol \
      --rpc-url "$RPC" --sender "$DEPLOYER" --broadcast >/tmp/attempt-$n.log 2>&1 || {
        echo "attempt $n: swap failed" >&2
        tail -5 /tmp/attempt-$n.log >&2
        return 1
      }

  local origin_tx
  origin_tx=$(python3 -c "
import json
d=json.load(open('$CONTRACTS/broadcast/TriggerOmniSignal.s.sol/1301/run-latest.json'))
print(d['transactions'][-1]['hash'])
")
  echo "attempt $n: origin $origin_tx"

  local deadline=$(( $(date +%s) + 2400 ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    local id pending latch
    id=$(cast call "$HOOK" "nextRequestId()(uint64)" --rpc-url "$RPC" 2>/dev/null)
    pending=$(cast call "$ADAPTER" "pendingRequestId()(uint64)" --rpc-url "$RPC" 2>/dev/null)
    latch=$(cast call "$HOOK" "requestOutstanding()(bool)" --rpc-url "$RPC" 2>/dev/null)
    if [ "$id" != "$before_id" ] && [ "$pending" = "0" ] && [ "$latch" = "false" ]; then
      local confirmed
      confirmed=$(cast call "$ADAPTER" "confirmedExposureWad()(int256)" --rpc-url "$RPC")
      echo "$n,$(python3 -c "print(int('$id',16))"),$origin_tx,$confirmed,yes,$(date -u +%FT%TZ)" >> "$OUT"
      echo "attempt $n: done confirmed=$confirmed"
      return 0
    fi
    ensure_no_debt
    sleep 30
  done
  echo "attempt $n: timed out waiting for callback" >&2
  echo "$n,,$origin_tx,,no,$(date -u +%FT%TZ)" >> "$OUT"
  return 1
}

export DEPLOYER=0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d
fail=0
for i in $(seq 1 "$N"); do
  attempt "$i" || fail=$((fail + 1))
done
echo "finished: $N attempts, $fail failures"
