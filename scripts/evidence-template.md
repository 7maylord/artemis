# Hedge attempt evidence

One row per hedge attempt. Fork simulations must be marked as such and are not
counted as live attempts.

| Field | Value |
| --- | --- |
| Attempt ID | |
| Mode | live / fork (circle one) |
| Chain / network | Unichain Sepolia (1301) / Reactive Lasna (5318007) |
| Epoch ID | |
| Request ID | |
| Hook signal ID | |
| Origin swap tx hash | |
| Lasna react tx hash | |
| Destination callback tx hash | |
| Venue execution tx hash(es) | |
| Observation method | exact source (pool sqrt price / oracle) |
| Target exposure (WAD) | |
| Confirmed exposure (WAD) | |
| Unhedged exposure at signal (WAD) | |
| Unhedged exposure at confirmation (WAD) | |
| Critical-drift path used | yes / no |
| Origin timestamp | |
| React timestamp | |
| Callback timestamp | |
| Confirmed timestamp | |
| origin → react (s) | |
| react → callback (s) | |
| callback → confirmation (s) | |
| end-to-end (s) | |
| Success / failure | |
| Gas used (callback) | |
| Gas used (venue) | |
| Venue costs / fees | |

Notes:

- Timestamps come from different chains with unsynchronised clocks. Report each
  stage separately and describe the measurement method; do not treat them as a
  single comparable clock.
- Unhedged-at-confirmation is measured against the signal-time inventory, the
  only authoritative exposure snapshot available at confirmation.
- Report per-stage and end-to-end distributions, sample size and failures.
  Testnet measurements are observations, not a production latency SLA.
