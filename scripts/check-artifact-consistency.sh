#!/usr/bin/env bash
# Read-only consistency check: manifests vs broadcast receipts vs ABIs vs frontend env.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$ROOT" <<'PY'
import json, os, re, sys
root = sys.argv[1]
live = json.load(open(f"{root}/deployments/artemis-unichain-sepolia.json"))
omni = json.load(open(f"{root}/deployments/reactive-omni-lasna-sepolia.json"))
envfile = f"{root}/frontend/.env.example"
env = {}
for line in open(envfile):
    line = line.strip()
    if line and not line.startswith('#') and '=' in line:
        k, v = line.split('=', 1)
        env[k] = v

errors = []
def check_address(name, address, env_key=None):
    if not re.fullmatch(r'0x[0-9a-fA-F]{40}', str(address or '')):
        errors.append(f"{name}: invalid address {address!r}")
        return
    abi_path = f"{root}/deployments/abis/{name}.json"
    if not os.path.exists(abi_path):
        errors.append(f"{name}: missing ABI {abi_path}")
    if env_key and env.get(env_key, '').lower() != address.lower():
        errors.append(f"{name}: {env_key} mismatch env={env.get(env_key)!r} manifest={address!r}")

for name, address in live['contracts'].items():
    key = {
        'ArtemisVault': 'NEXT_PUBLIC_LP_VAULT_ADDRESS',
        'UnderwriterVault': 'NEXT_PUBLIC_UNDERWRITER_ADDRESS',
        'UniPerpHedgeAdapter': 'NEXT_PUBLIC_ADAPTER_ADDRESS',
        'ArtemisHook': 'NEXT_PUBLIC_HOOK_ADDRESS',
        'EpochSettlement': 'NEXT_PUBLIC_SETTLEMENT_ADDRESS',
    }.get(name)
    check_address(name, address, key)
check_address('ArtemisReactive', omni['automation']['artemisReactive'], 'NEXT_PUBLIC_ARTEMIS_REACTIVE')
check_address('ArtemisCallback', omni['destination']['artemisCallback'], 'NEXT_PUBLIC_ARTEMIS_CALLBACK')

# Broadcast receipts must contain the manifest addresses for deployed contracts.
broadcast_files = []
for base in ('DeployArtemis.s.sol/1301', 'DeployArtemisReactive.s.sol/5318007', 'DeployArtemisCallback.s.sol/1301'):
    path = f"{root}/contracts/broadcast/{base}/run-latest.json"
    if os.path.exists(path): broadcast_files.append(path)
seen = set()
for path in broadcast_files:
    for tx in json.load(open(path)).get('transactions', []):
        if tx.get('contractAddress'): seen.add(tx['contractAddress'].lower())
for name, address in live['contracts'].items():
    if address.lower() in seen: continue
    tx = live.get('deploymentTransactions', {}).get(name)
    if not tx:
        errors.append(f"{name}: {address} not found in any broadcast receipt and no deployment transaction recorded")
        continue
    try:
        import subprocess
        receipt = json.loads(subprocess.check_output(
            ["cast", "receipt", tx, "--rpc-url", live['rpcUrl'], "--json"], text=True, stderr=subprocess.DEVNULL))
        created = (receipt.get('contractAddress') or '').lower()
        if created != address.lower():
            errors.append(f"{name}: deployment tx {tx} created {created!r}, manifest says {address!r}")
    except Exception as exc:
        errors.append(f"{name}: could not verify deployment tx {tx}: {exc}")

if errors:
    print("ARTIFACT CONSISTENCY: FAIL")
    for e in errors: print(" -", e)
    sys.exit(1)
print(f"ARTIFACT CONSISTENCY: OK ({len(broadcast_files)} broadcasts checked)")
PY
