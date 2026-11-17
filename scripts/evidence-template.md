# Hedge attempt evidence

One row per real hedge attempt. Fork simulations must be marked as such and are
not counted as live attempts.

| Field | Value |
| --- | --- |
| Attempt ID | |
| Mode | live / fork (circle one) |
| Chain / network | Unichain Sepolia (1301) |
| Epoch ID | |
| Request ID | |
| Hook signal ID | |
| Origin swap tx hash | |
| Lasna react tx hash | |
| Destination callback tx hash | |
| Venue execution tx hash(es) | |
| Observation method | FundingOracle.getMarkPrice / other (state exact source) |
| Observation timestamp | |
| Origin observed at | |
| Callback executed at | |
| Venue confirmed at | |
| Callback latency (s) | |
| Fill latency (s) | |
| Requested exposure (WAD) | |
| Confirmed exposure (WAD) | |
| Success / failure | |
| Gas used (callback) | |
| Gas used (venue) | |
| Venue costs / fees | |

Note: callback latency and fill latency are reported separately. Do not compute
an SLA from a small demonstration sample.
