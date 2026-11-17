# Artemis technical addendum

Updated November 16, 2026. Proposed implementation decisions supporting [the PRD](prd.md).

## Runtime and repository

- `contracts/`: Foundry Solidity project; current files are the Counter starter.
- `frontend/`: proposed Next.js/React, TypeScript, wagmi and viem frontend. Use a
  static-compatible build; no server routes, database, server signing, or API keys
  with privileged access. Browser RPC credentials must be public/restricted keys.
- `deployments/`: checked-in chain IDs, pinned dependency revisions, contract
  addresses, deployment blocks, ABIs, and verification/transaction references.
- `scripts/`: reproducible deployment/demo commands and evidence export. These
  are development tools, not a background production backend.

## Contract boundaries

| Proposed component | Responsibility |
| --- | --- |
| `ArtemisVault` | Batch enrollment, epoch state, LP share ownership, asset allocation, redemption |
| `ArtemisHook` | Pool permissions, bounded exposure calculation, target-hedge events |
| `ArtemisReactive` | Lasna subscriptions, request routing, completion observation, scheduled checks |
| `UniPerpHedgeAdapter` | Collateral custody, venue calls, actual positions, pending-order reconciliation |
| `UnderwriterVault` | USDC/ERC-4626 accounting, frozen active-epoch entry/exit, premium receipts, reserves |
| `EpochSettlement` | Resumable unwind, price observation, net accounting, coverage finalization |
| `PriceGuard` | Validated ETH/USDC price source, decimals, freshness/confidence/deviation bounds |

The epoch state machine is `Enrolling → Activating → Active → Closing → Settled`.
Activation failure enters `Cancelling → Refunded`; external failures enter a
recoverable state tied to the interrupted phase. Cancellation refunds only after
pending orders are reconciled and recovered assets are known; incurred costs are
allocated pro-rata. Closing must invalidate ordinary rebalance instructions and
drain/cancel outstanding orders before a final hedge close can settle.

Use one active epoch initially. Do not issue new LP shares or allow transfers once
entry amounts are fixed. Enrolling USDC remains escrowed and cancellable; activating
fixes the participant set before conversion/allocation. The proposal deliberately
trades continuous access for simpler defensible insurance accounting.

## Networks and money flow

Origin/destination: Unichain Sepolia (`1301`). Automation: Reactive Lasna (`5318007`).
All LP, margin, and coverage capital remains on Unichain Sepolia; no asset bridge
is required. Reactive transports instructions through its callback proxy.

Use a defined deposit allocation between LP assets and hedge margin. Read venue
margin requirements before activation and refuse an allocation unable to support
the configured hedge. Underwriter capital is separate from LP trading collateral;
no automatic borrowing from coverage reserves to rescue a short.

Oracle updates may require a public Pyth payload and a paid update transaction.
A browser fetch handles user-driven actions, but cannot provide unattended updates.
For background actions rely on a demonstrated public venue publisher/keeper or
already-published fresh on-chain prices. If unavailable, fail closed and surface
the dependency; do not silently introduce an Artemis oracle daemon.

## Omni integration

Use a pinned current Reactive library compatible with Solidity 0.8.29. Deploy one
`AbstractReactive` implementation and subscribe through `SYSTEM.subscribe(...)`.
Handle `react(LogRecord)` with `onlySystem`, verify the originating chain/address
and event shape, and request callbacks via `SYSTEM.requestCallbackV_1_0(...)`.
Resolve current proxy addresses from official docs at deployment; do not reuse
Lambda's historical deployment addresses or ReactVM identifiers.

The adapter inherits current `AbstractCallback`, configured with the destination
proxy and the authorized ArtemisReactive address. Apply **both**
`onlyServiceProvider` and `onlyCallbackSender(reactive_)`. The first callback
argument is the reactive-contract identity inserted by the proxy.

Each request includes strategy/epoch ID, monotonic request ID, absolute target
exposure, observation timestamp, expiry, and execution bounds. Absolute targets
are reconciled against confirmed positions, not summed as independent orders.
Completion/rejection events correlate to the same identifier. Never set confirmed
exposure from a submitted order; partial fills and timeout recovery must read the
venue state. A later target waits for pending orders to resolve or cancel.

Where no venue event is sufficient, scheduled Reactive checks can request a
destination reconciliation. That destination reads current venue state and emits
the resulting observation. A reactive contract cannot directly read another
chain's storage. Epoch deadlines and cooldowns use timestamps even when a cron
subscription is the wake-up mechanism. A permissionless settlement/reconciliation
entry point provides a recovery path if automation is underfunded; its predicates
must not bypass authentication on instruction-consuming methods.

Fund Lasna execution and destination callback gas separately from trading margin.
Monitor fee reserves/debt; callbacks can fail or stop when funds are exhausted.
User swap hooks only emit bounded signals; never perform venue trading inside
`afterSwap`, where external failures could revert normal swaps.

## Lambda reuse and provenance

Read actual source before adopting its math, vault structure, event schema, or
tests. Pin an upstream revision and retain applicable license notices. Record
reused files and Artemis-specific changes in `DEPENDENCIES.md` during setup.
Lambda's hedger targets Hyperliquid CoreWriter; UniPerp needs a new adapter and
different position/margin semantics. Upgrade callback authentication and separate
requested versus filled exposure rather than copying legacy behavior verbatim.

## Reserve and accounting details

Book coverage maximums before activation. Pending premiums are refundable escrow,
excluded from underwriter yield until activation succeeds. Use one settlement
price observation and one realized proceeds ledger per epoch. USDC amounts use
the configured token decimals; ETH amounts use WAD internally with explicit
conversion boundaries and rounding directions. Reserve/cap arithmetic rounds so
liabilities are never understated; payout rounding cannot exceed the reservation.

When underwriter shares are frozen, ERC-4626 `maxDeposit`, `maxMint`, `maxWithdraw`,
and `maxRedeem` reflect disabled operations and the mutating methods enforce them.
Prevent a first depositor/donation attack and use balance-delta accounting for
receipts; accept only allowlisted standard tokens. Direct donations cannot create
new LP principal or additional coverage. Accrue losses without unsigned underflow.

Settlement cannot depend on iterating over all LPs. Store total distributable
proceeds and per-share entitlements; users pull redemptions. Define deterministic
rounding dust treatment, bound total redeemed value, and require either complete
redemption or explicit liability carry-forward before starting the next epoch.

If external token loss causes insolvency despite reservation, freeze exits/claims,
record remaining assets and total obligations, and allocate recovery pro-rata
under a common snapshot. Do not pay early claimants in full from a deficient pool.

## References

- [Reactive callback contract API](https://dev.reactive.network/callback-contracts)
- [Reactive subscriptions and cron](https://dev.reactive.network/reactive-contracts)
- [Reactive execution funding](https://dev.reactive.network/economy)
- [UniPerp integration surface](https://github.com/uniiPERP/uniperp)
- [Lambda hedger](https://github.com/Hijanhv/lambda-protocol/blob/main/contracts/src/LambdaHedger.sol)
