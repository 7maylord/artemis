# Artemis implementation plan

Planning date: November 16, 2026; updated November 21, 2026 (Africa/Lagos). Target: demo freeze December 2;
submission by December 5, subject to the exact DoraHacks cutoff. Dates are delivery
targets, not a guarantee. [PRD](prd.md) is the product contract; [addendum](addendum.md)
defines component responsibilities.

## Decisions already made

1. Assume UniPerp works and integrate it immediately. No standalone validation sprint.
2. Use Unichain Sepolia for assets/contracts and Reactive Lasna for automation.
3. Build frontend + contracts; no custom API server, database, or signing bot.
4. Use Lambda as a pinned, attributed reference/dependency, not a renamed submission.
5. Ship one managed strategy, one epoch at a time, one coverage tier. Capped
   underwriter protection remains P0 alongside the hedge.
6. Treat HODL-relative coverage, batch epochs, and the proposed premium/cap/hedge
   numbers as explicit implementation defaults requiring scenario testing.

## 1. Setup and first venue integration — November 16–18

**Deliverables**

- Preserve the existing Foundry scaffold; replace Counter examples when real
  Artemis contracts are introduced. Pin Uniswap v4, Reactive Omni, and vault
  libraries. Record Lambda revision, licenses, reused files, and modifications.
- Add deployment config, safe environment examples without secrets, testnet token
  definitions, and exact UniPerp market identifiers/interfaces used by the adapter.
- Implement a narrow `UniPerpHedgeAdapter` that owns its collateral and positions.
  Confirm whether closing/reducing/increasing means modifying one position or
  managing multiple venue position IDs; expose aggregate confirmed ETH exposure.
- Implement requested/pending/confirmed exposure, deadlines, slippage bounds,
  margin checks, and actual venue-state reconciliation.
- Integrate public oracle updates and available venue execution services. Record
  whether any permissioned service is required and who operates it.

**Acceptance:** a contract-owned testnet short can open, change exposure, close,
and return collateral; store transaction evidence and reconcile actual P&L/fees.
This is development of the real adapter, not a pre-build approval gate. If blocked,
continue independent work with a labeled local test double and report the specific
venue issue. A local double cannot satisfy the final live-integration criterion.

## 2. Managed pool and hook — November 19–21

- Implement batch LP enrollment and cancellation, then epoch activation allocation
  across one concentrated ETH/USDC LP position and separate hedge margin.
- Snapshot entry basket and participant shares; prevent active-epoch inflows,
  receipt transfers, and premature redemptions.
- Implement correct range-aware ETH exposure with token-order and decimal tests.
- Implement hooks and CREATE2 permission-address mining. Emit target signals on
  relevant swaps and strategy allocation changes; support a zero target on unwind.
- Apply a drift band and timestamp-based cooldown to avoid overtrading; preserve
  the latest desired target while an earlier request is unresolved. Verify the
  implemented critical-drift threshold for a prompt protective adjustment that
  can bypass the ordinary cooldown, with bounded, epoch-snapshotted parameters.
  Do not describe this as a latency guarantee.

**Acceptance:** Foundry tests prove actual managed inventory/exposure across
in-range and out-of-range states; swaps generate bounded, correctly sized signals.
No loop over LPs or external venue calls runs in the swap callback.

## 3. Reactive Omni loop — November 22–24

- Deploy `ArtemisReactive` on Lasna, subscribe to the hook, and route current-API
  callbacks to the adapter. Set both proxy and reactive-sender authentication.
- Fund gas on both networks. Add request IDs, expiry, epoch identity, and
  stale/duplicate/wrong-origin guards. Deployment wiring must resolve cyclic
  addresses safely (predicted CREATE addresses or restricted one-time setup).
- Connect venue confirmation events or scheduled destination reconciliation.
  Track pending orders, partial fills, rejected orders, and safe retry/cancellation.
- Add scheduled epoch checks and recovery entry points. No foreground browser is
  required after activation. Scheduled checks use actual timestamps for deadlines.

**Acceptance:** real swap → origin event → Lasna transaction → destination callback
→ confirmed venue exposure, with linked transaction hashes. A forged callback,
duplicate request, or delayed old-epoch request cannot alter the strategy. Record
the target and confirmed exposure, unhedged exposure at signal and confirmation,
and origin → react → callback → confirmation timestamps. Publish per-stage and
end-to-end latency separately, including timestamp/clock limitations.

## 4. Reserved coverage and settlement — November 25–28

- Implement USDC underwriter vault, share accounting, activation reservations,
  active-epoch entry/redemption restrictions, and pending-versus-earned premiums.
- Snapshot coverage terms and reserve the full policy maximum before activation.
- Implement resumable epoch close: halt ordinary signals, reconcile/cancel
  pending orders, remove LP liquidity, close hedge, collect fees, recover margin,
  and value the holding benchmark at the defined settlement observation.
- Implement the residual-shortfall formula, capped payout, unused-reserve release,
  and pull-based pro-rata LP redemption. Keep costs, collateral, and profits distinct.
- Add stale-price, failed-close, automation-debt, and reserve-insolvency paths.
  Preserve active policy terms; never guess venue proceeds to finish a demo.

**Acceptance:** no-claim, partial-claim, cap-hit, and activation-cancellation cases;
no double payouts, locked-capital withdrawals, donation inflation, or unsigned
loss underflow. Closing an old epoch cannot reopen a short through a delayed call.
Use deterministic local scenarios for extreme prices and label them accurately.

## 5. Frontend — shell November 18; integration November 26–30

Build the visual shell while contract interfaces stabilize, then replace fixtures
with RPC reads and wallet transactions. Fixtures must be visibly marked and absent
from the submitted live flow.

- LP page: terms, enrollment, epoch status, LP exposure, target/pending/confirmed
  hedge, coverage limit, estimated versus final proceeds, settlement, redemption.
- Underwriter page: deposit, reserved/free capital, earned premiums, claims, and
  redemption availability with explanations of frozen operations.
- Activity view: correlated chain events and explorer links; show errors, retries,
  missing oracle data, gas funding, and pending venue execution. For each request,
  show target versus confirmed exposure, unhedged-exposure reduction, each timing
  stage, and whether the critical-drift path was used.
- Use deployment-block-bounded, paginated log reads and reconnect-safe polling;
  contract views remain authoritative. Handle wrong chain, wallet rejection,
  transaction replacement, RPC throttling, and browser reload during pending work.
- Read the venue's Chainlink-backed execution price directly on-chain. The
  testnet deployment permits a 24-hour freshness bound because of feed cadence;
  a mainnet deployment must use a separately reviewed, tighter bound. No browser
  API key, relayer, or price-update transaction is part of the execution path.

**Acceptance:** a fresh wallet completes LP and underwriter flows on the supported
testnet; a disconnected browser does not stop automation. No backend process or
browser-exposed privileged key is required. Provide an RPC fallback or configurable
endpoint, and clearly show when the UI cannot establish current state.

## 6. Verification and submission — December 1–5

December 1–2: fix integration failures and freeze the demo. December 3–4: publish
reproduction instructions, evidence, and video. December 5: final cutoff check
and submission buffer. Do not schedule core functionality for the last day.

- Run `forge build`, `forge fmt --check`, unit/integration tests, focused fuzz and
  invariant suites, and frontend typecheck/lint/build plus critical wallet-flow
  browser tests. Add scripts with those names when the frontend is scaffolded.
- Invariants: confirmed exposure follows venue state; issued claims never exceed
  reservations; ordinary withdrawals never spend reserved capital; shares and
  redemption totals conserve value; settled epochs cannot mutate through callbacks.
- Record at least ten real hedge attempts with request ID, all available hashes,
  observation method, origin/react/callback/confirmation times, target and
  confirmed exposure, unhedged exposure at signal and confirmation, success/failure,
  gas, and venue costs. Identify cross-chain timestamp limitations; report sample
  size, per-stage and end-to-end latency distributions, and failures. State that
  testnet measurements are observations—not a production latency SLA.
- Publish deployment manifests, verified sources where supported, current ABIs,
  setup/faucet instructions, admin/trust assumptions, known limitations, and licenses.
- Make a video under three minutes covering an LP action, automatic hedge, the
  funded coverage reserve, settlement/payout, and verifiable chain evidence.
- Clearly distinguish live UniPerp trades from fork/local simulations and distinguish
  Lambda-derived code from work implemented for this event.

**Acceptance:** another developer can reproduce the supported live path from the
repository. Submit the public repository, contract addresses, complete callback
transaction evidence, and video under the organizer's current requirements.

## Scope cuts if time tightens

Cut dynamic fee experiments, charts, extra assets, multiple venues, Aave yield,
custom indexing, and visual polish before cutting actual hedging, reserved coverage,
settlement correctness, or transaction evidence. Keep the frontend small and direct.
Do not ship a simulated hedge as a live one to meet the calendar.

## Backend decision

The MVP needs **frontend + contracts + external infrastructure**, not an Artemis
backend. RPC providers serve chain state; Reactive schedules/delivers actions;
the venue supplies its documented pricing/execution services. A future indexer,
notifications service, or analytics API can be added if event history grows.
If integration reveals a required operator-only oracle/keeper service, report the
changed assumption before adding an always-on service. A manual demo action must
be labeled and cannot establish unattended automation.

## References

- [Buildathon submission rules](https://blog.reactive.network/reactive-omni-buildathon-thirty-days-to-find-out-what-one-second-buys/)
- [UniPerp](https://github.com/uniiPERP/uniperp)
- [Lambda](https://github.com/Hijanhv/lambda-protocol)
- [Current Omni contract API](https://dev.reactive.network/reactive-contracts)
- [Callback authorization](https://dev.reactive.network/callback-contracts)
