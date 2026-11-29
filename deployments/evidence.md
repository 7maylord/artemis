# Hedge attempt evidence

One row per hedge attempt. "Live" means real testnet transactions through the
self-deployed UniPerp venue with mock assets; "fork" means a Foundry simulation
and is never counted as live evidence.

> Historical only: Attempt 001 belongs to the superseded pre-November 27 stack.
> The current addresses are in the deployment manifests and require a new full-loop
> proof after a fresh Chainlink-backed price observation and epoch arm.

| Field | Attempt 001 |
| --- | --- |
| Mode | live (testnet, mock assets) |
| Chain / network | Unichain Sepolia (1301) / Reactive Lasna (5318007) |
| Epoch ID | 1 |
| Request ID | 1 |
| Hook signal ID | 1 |
| Origin swap tx hash | `0xa4e4faa1f56b1088d1f53538dc6c0dacd63668de4cbe5069f98b2cd988e8ac97` |
| Lasna react tx hash | `0x0f428deaa134becee82e3c4acf1e8ed8658785e7c8f2ea574013833c7236e209` |
| Destination callback tx hash | `0x65d96782c1726d2e470074a3b1c27743995b579362b750c12fb014f75f8fe715` |
| Venue execution tx hash(es) | same callback transaction (adapter → venue → router) |
| Observation method | `HedgeTargetSet.priceWad` derived from v4 pool `StateView.getSlot0`; settlement uses `UniPerpPriceSource` → `FundingOracle.getMarkPrice` |
| Observation timestamp | hook signal event `timestamp` field |
| Origin observed at | block containing origin swap |
| Callback executed at | block `68327896` |
| Venue confirmed at | same transaction as callback |
| Callback latency (s) | see note below |
| Fill latency (s) | 0 — synchronous venue call in same transaction |
| Requested exposure (WAD) | `-65648049999999974` |
| Confirmed exposure (WAD) | `-65648050000000000` |
| Success / failure | success |
| Gas used (callback) | 976,345 (receipt `0x65d96782…f75f8fe715`) |
| Gas used (venue) | included in callback transaction |
| Venue costs / fees | mock venue, no fee charged |

## Notes on this sample

- **Sample size is 1.** No latency SLA, success rate, or performance claim can be
  made from it. Other attempts during development were intentionally replayed
  against reused pools and were skipped by the reactive contract because the
  pool price had degraded; they are recorded as failures only in the broadcast
  logs, not as successful hedge evidence.
- **Cross-chain timestamps are not directly comparable.** The origin signal
  carries a Unichain block timestamp, the `react()` execution is a Lasna block
  timestamp, and the callback is a later Unichain block. Clocks are not
  synchronized across chains, so "callback latency" here is wall-clock
  observation, not a protocol-guaranteed measurement.
- **Callback latency includes network delivery.** Destination delivery took
  minutes in this environment; the reactive order expiry is 24 h and the
  callback observation window is 24 h to tolerate that. Those are demo-safe
  defaults, not production values.
- **Callback gas is measured, not guessed.** `executeHedge` estimates at ~978k
  gas; the proxy withholds 80k (`_extraGas`) + 50k (`_maxChargeGas`), so the
  configured limit is 2.5M. Failed callbacks are still charged.
- The current venue mark price derives from Chainlink data on-chain. It needs no
  operator-only keeper, API key, or paid update payload.

## Reproducing an attempt

See `scripts/collect-attempt.sh` to assemble the same fields from three tx
hashes, and `deployments/artemis-unichain-sepolia.json` for the live addresses.
