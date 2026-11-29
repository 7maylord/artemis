---
title: Artemis — Automated LP Hedging and Capped Loss Coverage
status: final
version: 2.0
created: 2026-11-15
updated: 2026-11-21
---

# Artemis product requirements

## 1. Purpose and vision

Artemis combines a managed Uniswap v4 liquidity position, automated short hedging,
and an underwriter-funded reserve that pays a defined portion of residual losses.
The MVP is a public-testnet prototype for the **Reactive Omni Buildathon — Every
Second Counts**, ending December 5, 2026. It demonstrates actual position changes
and bounded payouts; it does not promise complete loss protection or fixed yield.

This document defines product behavior. [The implementation plan](implementation-plan.md)
defines the delivery sequence; [the technical addendum](addendum.md) defines the
contract boundaries. Prior decisions and assumptions are recorded in
[the decision log](.decision-log.md).

**User-directed assumption:** UniPerp works on Unichain Sepolia. Proceed directly
with implementation, without a standalone venue-validation phase. Successful
trading and settlement remain acceptance criteria, not facts already established.

Lambda is a reference and potential code dependency. Artemis's contribution is
the UniPerp integration, Omni migration, confirmed-exposure accounting, and
explicitly reserved coverage with a complete user flow. Do not claim that Lambda
lacks insurance: its repository already describes an insurance reserve.

## 2. Users and MVP boundaries

- **LP:** deposits test capital, understands the hedge and coverage terms, observes
  execution, and redeems settled proceeds plus any eligible coverage payout.
- **Underwriter:** deposits test USDC, earns premiums, bears capped claims, and can
  distinguish withdrawable capital from capital reserved for active policies.
- **Judge/operator:** reproduces a swap-to-hedge loop, inspects transactions and
  latency, funds automation gas, and demonstrates settlement and failure recovery.

The MVP supports one ETH/test-USDC pool, one fixed liquidity range per epoch,
one aggregated LP strategy, one UniPerp ETH short market, and one coverage tier.
Use the venue's actual collateral token; do not assume Circle test USDC is accepted.
All strategy assets and coverage assets stay on Unichain Sepolia. Reactive logic
runs on Lasna. Users interact through a wallet-connected frontend.

**Proposed scope assumptions:** LPs enroll before an epoch starts; active epochs
accept no new LP deposits or discretionary partial withdrawals. LP receipts are
nontransferable for the MVP. Settlement is collective and redemptions are pro-rata,
avoiding per-user hedge allocation and entry-price ambiguity. Users can cancel
unactivated deposits. No early redemption is promised once capital is deployed.

## 3. Protection definition

**Proposed benchmark:** preserve the original IL-oriented intent by measuring
shortfall against holding the entry token basket, rather than guaranteeing dollar
principal. This remains a product assumption, not an economically proven strategy.
Delta hedging reduces directional exposure; it does not by itself eliminate this
holding-relative shortfall, particularly in a rising market.

At activation record the epoch's ETH and USDC quantities after the initial asset
conversion but before the premium and strategy-entry costs. Include the USDC
allocated to hedge margin in that basket. User network gas is excluded. At exit:

```text
holdValue = entryETH × settlementETHPrice + entryUSDC
strategyValue = net realized strategy proceeds before the insurance payout
eligibleShortfall = max(holdValue − strategyValue, 0)
maximumPayout = entryCapitalUSDC × capBps / 10,000
payout = min(eligibleShortfall × coverageBps / 10,000, maximumPayout)
```

`strategyValue` includes recovered LP principal, collected LP fees, idle balances,
and returned hedge collateral including realized hedge P&L, net of all strategy
costs and premiums. Count each amount exactly once. A margin transfer is not
profit. Compare values at a single recorded settlement-price observation after
unwinding; do not substitute the full-range `2√r/(1+r)−1` formula for actual
concentrated-position accounting.

**Proposed demo defaults:** cover 35% of eligible shortfall, capped at 5% of entry
capital, with a disclosed 25-basis-point enrollment premium and a partial hedge
target of 65% of measured ETH exposure. These are configurable test parameters,
not actuarial pricing or validated optimal values. Snapshot terms per epoch;
configuration changes apply only to subsequent epochs.

Reserve the entire `maximumPayout` in underwriter capital before activation.
The enrollment premium is refunded if activation never succeeds. Coverage starts
only when allocation, reserve booking, and the initial confirmed hedge succeed.
If initial execution fails, enter an unwind/refund path with actual costs disclosed.
Already-active coverage cannot be retroactively reduced after a hedge failure.

## 4. Functional requirements

### LP strategy and execution

- **FR-1 — Enrollment:** display asset requirements, premium, hedge ratio, loss
  benchmark, maximum payout, epoch duration, and withdrawal restrictions before
  accepting deposits. Reject unsupported tokens and zero-value enrollments.
- **FR-2 — Activation:** start an epoch only with sufficient LP capital, reserved
  coverage, funded margin, a usable oracle, and funded automation. Define a
  bounded initial-hedge deadline; failure leads to cancellation/unwind, not a
  silently active policy. No new deposits after the entry basket is fixed.
- **FR-3 — Exposure:** derive ETH exposure from the managed position's actual
  liquidity, ticks, token ordering, and decimals. Recompute after relevant swaps
  and strategy liquidity changes, including initial allocation and unwind.
- **FR-4 — Automation:** emit an absolute hedge target when drift exceeds a
  configured band. Support a separately configured critical-drift threshold
  that bypasses the ordinary cooldown for a prompt protective adjustment; normal
  drift continues to use the cooldown to limit churn. Reactive delivers the
  request to the UniPerp adapter; users must not need to leave the frontend open
  for subsequent adjustments. Any volatility-aware band tuning is bounded,
  snapshot per epoch, and cannot weaken an already-active policy.
- **FR-5 — Truthful state:** track requested, pending, partially filled, confirmed,
  failed, and closing exposure separately. An order submission or callback
  receipt does not mean a hedge exists. Read authoritative venue position state.
- **FR-6 — Recovery:** reject forged, duplicate, expired, wrong-epoch, and outdated
  requests. Retry from the latest authoritative target and actual exposure.
  Allow at most one unresolved venue adjustment per strategy. Timeout alone
  cannot erase an order that may still execute. Reconcile/cancel it first.

### Coverage and underwriters

- **FR-7 — Underwriting:** expose total assets, reserved liability, free capital,
  earned premiums, paid claims, and share value. Withdrawals cannot consume
  reserved liabilities. For the MVP, freeze underwriter entry and redemption
  while an epoch has active liabilities; cancel queued requests without moving
  locked assets. Conservative share valuation and first-depositor protections
  must prevent entry/exit arbitrage and donation-based share manipulation.
- **FR-8 — Premiums:** collect the disclosed premium in USDC at successful
  activation into the coverage vault. Dynamic LP fees alone do not fund insurance.
  Swap-fee-funded premiums are deferred until explicit hook accounting is built.
- **FR-9 — Settlement:** at epoch end stop ordinary rebalances, remove LP liquidity,
  close the actual hedge, collect fees, recover margin, and finalize accounting.
  Finalization requires no pending executable orders or unresolved venue assets.
  Failed steps are resumable without repeating completed transfers.
- **FR-10 — Claims:** calculate the formula above, debit reserved capital once,
  release unused reservations, and allow pro-rata LP redemptions. Claiming twice
  or through multiple wallets cannot increase the aggregate epoch payout.
- **FR-11 — Degraded operation:** pause new activation for stale prices, exhausted
  automation funds, venue failure, or reserve deficits. Existing positions retain
  their terms. Show unsettled assets explicitly. Permit narrowly scoped on-chain
  recovery calls; never invent a zero venue balance to force settlement.
  If actual reserve assets fall below booked obligations, freeze claims until
  a common pro-rata recovery allocation is fixed; no first-claimant preference.

### Frontend and evidence

- **FR-12 — LP dashboard:** provide enrollment, position/exposure status, coverage,
  pending actions, settlement, and redemption. Show estimates separately from
  confirmed balances and explain stale/unavailable data.
- **FR-13 — Underwriter dashboard:** provide deposit/redemption controls and
  reserve/premium/claim accounting. Disable unavailable actions with a reason.
- **FR-14 — Execution timeline:** link origin, Reactive, callback, and confirmed
  execution transactions using one epoch/request identifier. For every attempt,
  display the target and confirmed exposure, exposure remaining unhedged at
  signal and confirmation, origin-to-react, react-to-callback, callback-to-
  confirmation, and end-to-end durations when timestamps are available. Display
  failures and retries rather than omitting them from the measured sample.
- **FR-15 — Reproducible demo:** provide a public repository, deployed addresses,
  verified contract sources where supported, full-loop transaction evidence,
  setup instructions, dependency attribution, and a video under three minutes.

## 5. Architecture constraints and quality

**No custom application backend or database is planned.** Contracts are the source
of truth. The frontend uses wallet signing, direct RPC reads, and bounded event
queries. Reactive supplies automation. The execution-price contract reads the
venue's Chainlink-backed price on-chain, so a browser never holds an oracle API
key or submits a price-update payload. The 24-hour freshness bound is
testnet-only; mainnet requires a separately reviewed tighter configuration.

This does not remove external dependencies: RPC availability, Chainlink feed
availability, UniPerp's execution/keeper services if any, and Reactive callback
delivery all matter. Do not hide those dependencies behind a claim of fully
autonomous operation.

- Authenticate both callback proxy and authorized reactive-contract identity.
- Use deadlines and cooldowns based on timestamps, and monotonic request IDs.
- Keep swaps bounded in gas; never iterate over LPs inside a hook callback.
- Use manipulation-resistant, freshness-checked settlement pricing. A thin
  test pool's spot price alone must not authorize an insurance payout.
- Publish every demo trust assumption and admin power. Pause authority cannot
  rewrite active coverage terms or arbitrarily withdraw reserved funds.
- Track actual event-to-confirmed-hedge latency and time unhedged. One-second
  Reactive blocks are not a one-second end-to-end execution guarantee: origin
  inclusion, event propagation, callback scheduling, destination inclusion, and
  venue execution remain distinct stages. Testnet measurements are observations,
  not a production latency SLA.
- Unit, integration, fuzz, and invariant checks must cover value conservation,
  reserve accounting, authentication, stale orders, and partial/failing execution.

## 6. Delivery scope and success

**P0:** live hook/Reactive/UniPerp loop, confirmed hedge accounting, one capped
coverage tier, funded underwriting, epoch settlement, both dashboards, tests,
deployment records, and submission materials. Insurance is core, not a stretch goal.

**P1 after P0:** dynamic LP fees, correctly accounted swap surcharges, richer
analytics, and additional failure demonstrations. **Deferred:** Aave yield,
multiple venues/pools, transferable LP receipts, continuous subscription and
redemption, AI, cross-chain collateral bridging, and mainnet deployment.

Success means a reproducible enrolled LP → live hedge → closed hedge → settled
position → eligible payout/redemption flow. Collect at least ten hedge attempts
and report success/failure counts, per-stage and end-to-end latency distributions,
and unhedged-exposure reduction from signal to confirmation. Publish the sample
size, timestamp source, clock-comparability limitations, and failures. Small-
sample testnet figures are demonstrations, not a production latency SLA. Include
both a no-claim and a capped-claim test scenario. Deterministic local scenarios
may drive extreme prices; distinguish them from live-testnet evidence. Never
manipulate a shared venue for the demo.

Counter-metrics: gas and venue costs per adjustment, turnover, time unhedged,
failed requests, and remaining free underwriting capacity. Faster execution is
not success if it causes excess trading or incorrect coverage accounting.

## 7. Assumptions and revisit conditions

| Assumption | Owner / revisit point |
| --- | --- |
| UniPerp accepts contract-owned ETH shorts and settles them correctly | Contract implementer; first live integration, no separate research phase |
| One batch epoch and a holding-relative benchmark are adequate | Product owner; review before accounting code is frozen |
| 35% coverage, 5% cap, 25 bp premium, 65% hedge are suitable demo inputs | Product/contract implementer; scenario tests, not APY marketing |
| Chainlink feed freshness is within the reviewed bound for the target network | Deployment operator; before arming a live epoch |
| A short timestamp-based demo epoch is acceptable | Product owner; disclose duration in UI, snapshot on activation |
| Supported test tokens are available from faucets | Deployment operator; first deployment |

If UniPerp fails integration, isolate the blocker in the adapter and report it.
Continue independent hook, coverage, and UI work with a clearly labeled local
test double. Do not relabel that fallback as a live hedge or silently choose a
new venue. Verify the exact submission cutoff on DoraHacks before final upload.

## 8. Primary references

- [Buildathon requirements](https://blog.reactive.network/reactive-omni-buildathon-thirty-days-to-find-out-what-one-second-buys/)
- [Reactive contracts](https://dev.reactive.network/reactive-contracts)
- [Callback authentication](https://dev.reactive.network/callback-contracts)
- [Supported networks](https://dev.reactive.network/origins-and-destinations)
- [Lambda source](https://github.com/Hijanhv/lambda-protocol)
- [UniPerp source and published deployments](https://github.com/uniiPERP/uniperp)
