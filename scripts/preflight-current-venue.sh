#!/usr/bin/env bash
# Read-only current-head preflight of the active venue, Artemis stack and oracle.
# Never signs or broadcasts anything. Output is a JSON record for the test matrix.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIVE="$ROOT/deployments/artemis-unichain-sepolia.json"
VENUE="$ROOT/deployments/uniperp-artemis-owned-unichain-sepolia.json"
OMNI="$ROOT/deployments/reactive-omni-lasna-sepolia.json"

RPC=$(jq -er '.rpcUrl' "$LIVE")
LASNA=$(jq -er '.automation.rpc' "$OMNI")
CHAIN=$(jq -er '.chainId' "$LIVE")
for cmd in cast jq; do command -v "$cmd" >/dev/null || { echo "missing: $cmd" >&2; exit 1; }; done

read_contract() { cast call "$1" "$2" --rpc-url "$3" 2>&1 | head -1; }
addr() { jq -er "$1" "$2"; }

ART_VAULT=$(addr '.contracts.ArtemisVault' "$LIVE")
ART_ADAPTER=$(addr '.contracts.UniPerpHedgeAdapter' "$LIVE")
ART_HOOK=$(addr '.contracts.ArtemisHook' "$LIVE")
UW=$(addr '.contracts.UnderwriterVault' "$LIVE")
SETTLEMENT=$(addr '.contracts.EpochSettlement' "$LIVE")
VENUE_ADDR=$(addr '.contracts.UniPerpVenue' "$LIVE")
PRICE=$(addr '.contracts.UniPerpPriceSource' "$LIVE")
RELAY=$(addr '.automation.artemisReactive' "$OMNI")
CALLBACK=$(addr '.destination.artemisCallback' "$OMNI")

block=$(cast block-number --rpc-url "$RPC")
block_hash=$(cast block "$block" --field hash --rpc-url "$RPC")
lasna_block=$(cast block-number --rpc-url "$LASNA")
code() { printf '%s' "$(cast code "$1" --rpc-url "$2" 2>/dev/null | wc -c | tr -d ' ')"; }

python3 - "$RPC" "$LASNA" "$CHAIN" "$block" "$block_hash" "$lasna_block" \
  "$ART_VAULT" "$ART_ADAPTER" "$ART_HOOK" "$UW" "$SETTLEMENT" "$VENUE_ADDR" "$PRICE" "$RELAY" "$CALLBACK" \
  <<'PY'
import json, subprocess, sys
(rpc, lasna, chain, block, block_hash, lasna_block, vault, adapter, hook, uw, settlement, venue, price, relay, callback) = sys.argv[1:]

def call(to, sig, url=rpc, *args):
    try:
        out = subprocess.check_output(["cast", "call", to, sig, *args, "--rpc-url", url], text=True, stderr=subprocess.DEVNULL).strip()
        return out.splitlines()[0] if out else None
    except Exception:
        return "ERROR"

def live(code_addr, url=rpc):
    try:
        out = subprocess.check_output(["cast", "code", code_addr, "--rpc-url", url], text=True, stderr=subprocess.DEVNULL)
        return len(out.strip()) > 2
    except Exception:
        return False

record = {
  "generatedAt": subprocess.check_output(["date", "-u", "+%FT%TZ"], text=True).strip(),
  "chainId": chain,
  "destinationBlock": int(block),
  "destinationBlockHash": block_hash,
  "lasnaBlock": int(lasna_block),
  "live": {
    "vault": live(vault),
    "adapter": live(adapter),
    "hook": live(hook),
    "underwriter": live(uw),
    "settlement": live(settlement),
    "venue": live(venue),
    "priceSource": live(price),
    "reactive": live(relay, lasna),
    "callback": live(callback),
  },
  "state": {
    "vaultState": call(vault, "state()(uint8)"),
    "epochId": call(vault, "currentEpochId()(uint64)"),
    "hookActive": call(hook, "active()(bool)"),
    "hookOutstanding": call(hook, "requestOutstanding()(bool)"),
    "adapterPending": call(adapter, "pendingRequestId()(uint64)"),
    "adapterConfirmed": call(adapter, "confirmedExposureWad()(int256)"),
    "venueAggregate": call(adapter, "aggregateVenueExposureWad()(int256)"),
    "reactiveDebt": call("0x8888888888888888888888888888888888888888", "debt(address)(uint256)", lasna, relay),
    "callbackRecipient": call(relay, "callbackRecipient()(address)", lasna),
    "adapterController": call(adapter, "controller()(address)"),
    "hookAcknowledger": call(hook, "acknowledger()(address)"),
  },
  "caveats": [
    "Read-only; no signature or broadcast. A successful read is not a successful hedge.",
    "Timestamp fields across Unichain and Lasna are not clock-synchronised.",
  ],
}
print(json.dumps(record, indent=2))
PY
