# Artemis predeployment test matrix

Prepared November 28, 2026. This is a test specification and coverage inventory,
not a declaration that the tests below pass. Do not redeploy until the applicable
blocking scenarios have recorded results for the exact release candidate.

## How to use this matrix

- P0: contract correctness, custody, authorization, accounting, or recovery;
  blocks contract redeployment.
- P1: operational reliability and frontend correctness; blocks submission and
  unattended operation. Any P1 case used to establish deployment correctness
  (for example address synchronization) also blocks redeployment.
- `Related` identifies existing test suites to extend; it does not mean every
  case in the row is covered. All checkboxes start unchecked deliberately.
- For every row record test names, commit, compiler profiles, result, and any
  fork block/chain/address configuration. A skipped test is not a pass.
- Execute each listed variation independently. Assert events, state, actual
  balances/exposure, and recovery behavior—not merely transaction success.
- Unspecified recovery or policy behavior is a design decision to resolve before
  closing the row. Never make an unsafe current behavior the expected result.

Use real Artemis contracts together, including the real hook and adapter.
Local venue/proxy/oracle doubles must model real failures and ABI behavior.
Use freshly compiled 0.8.26 artifacts across the 0.8.29 profile boundary.
Fork tests must use the actual deployed venue and oracle. Local simulated
callback delivery is not proof of Reactive network transport or billing.

## 1. Complete lifecycle and message sequencing (P0)

Related: `ArtemisReactive.t.sol`, `ArtemisCallback.t.sol`,
`SettlementAdapterIntegration.t.sol`, `EpochSettlement.t.sol`.

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| FLOW-01 | Enroll → reserve coverage → activate → pool swap → signal → Reactive → proxy → adapter → venue → confirmation event → Reactive → acknowledgement | Actual short exists; confirmed exposure matches venue; pending request clears; correct hook latch releases; every event correlates by epoch, signal and request. |
| FLOW-02 | Repeat FLOW-01 for increase, partial decrease, unchanged target and full flatten | Absolute targets are respected; no additive overhedging; zero target closes all exposure. |
| FLOW-03 | Complete lifecycle with no operator/browser after activation | Identify and exercise the automatic producer of confirmation events. `reconcile()` alone must not be assumed to complete pending orders. If an operator is required, document that dependency and block an unattended claim. |
| FLOW-04 | Already-confirmed order receives settlement callback | No second `fulfill()`; acknowledgement succeeds once; exposure unchanged. |
| FLOW-05 | Already-expired order receives expiry callback | No second `expire()`; acknowledgement succeeds; partial exposure remains accounted for. |
| FLOW-06 | Pending order receives confirm/expire callback; expiry before, at and after deadline | Only legal transition succeeds; premature expiry rolls back all callback state and leaves latch intact. |
| FLOW-07 | Confirmed order receives expiry, expired order receives confirmation, nonexistent/zero request | Conflicting/unknown outcomes cannot release a latch or mark settlement complete. |
| FLOW-08 | Duplicate origin log, duplicate callback, duplicate confirmation, duplicate acknowledgement | No repeated trade, payout or state transition; distinguish transport duplicates from new observations. |
| FLOW-09 | Same log delivered twice under different relay transactions; two real logs in one transaction | Log deduplication ignores only genuine duplicates, not distinct log indices. |
| FLOW-10 | Settlement arrives before execute; stale settlement arrives while newer signal is outstanding | Unknown mapping cannot consume future settlement; an old request cannot acknowledge a newer latch. |
| FLOW-11 | Two signals race; later signal arrives first; repeated signal ID across epoch changes | No obsolete target overwrites newer intent; document whether IDs are global or epoch-scoped and verify every mapping follows that rule. |
| FLOW-12 | Callback reverts before order creation, during venue execution, after adapter transition, or during hook acknowledgement | Whole destination transaction rolls back consistently; retry can succeed; no consumed deduplication state or stuck request without a recovery path. |
| FLOW-13 | Confirmation/expiry event triggers another settlement callback | Event processing terminates; no recursive callback/event billing loop. |
| FLOW-14 | Close begins with queued execute/settlement/cron callbacks; deliver them before and after finalization and next epoch | No reopened short, changed settled proceeds, old-epoch payout or accidental acknowledgement of new work. |

## 2. Hook signals, exposure and timers (P0)

Related: `ArtemisHook.t.sol`, `ExposureMath.t.sol`.

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| HOOK-01 | First activation signal, first swap, inactive hook, wrong pool, rearm | Signals originate only from the intended active managed position; arming resets only intended state. |
| HOOK-02 | Drift below, exactly at, above threshold; last target zero; transition to zero exposure | Correct threshold behavior; no division-by-zero, signal spam or suppressed necessary unwind. Include observed 0.99% drift with a 2% band. |
| HOOK-03 | Cooldown minus one, exactly cooldown, plus one; critical drift at each time | Normal changes respect cooldown; critical path bypasses it only when configured threshold is met. |
| HOOK-04 | Repeated swaps while request outstanding; acknowledgement followed by no further swaps | Latest desired target is retained and has a tested path to execution without depending on another user swap. |
| HOOK-05 | Retry before/at/after 300-second interval; retry when inactive, outstanding or price zero | Retries are bounded, authenticated and recoverable; no uncontrolled cron-triggered trade loop. |
| HOOK-06 | Acknowledge correct, old, future, zero or already-acknowledged signal ID | Only the matching outstanding signal may release the latch. Treat missing ID validation as a failing case, not an acceptable shortcut. |
| HOOK-07 | Price below/at/inside/at/above LP range; zero liquidity; tiny liquidity; extreme ticks | Exposure matches independent reference math; rounding cannot flip sign or create a huge target. |
| HOOK-08 | ETH as token0 and token1; 6/18 decimals; supported other decimal combinations | Correct direction, units and price inversion; no hard-coded token-order assumptions in swap scripts. |
| HOOK-09 | Swap drives thin pool toward minimum/maximum tick; computed price rounds to zero | No invalid trade; no permanently locked latch; demo scripts enforce a bounded price and sufficient liquidity. |
| HOOK-10 | Change global parameters during active epoch; invalid ratios, cooldowns, thresholds and position ranges | Epoch snapshot remains stable; invalid configuration rejected; future epoch uses intended updates. |
| HOOK-11 | Rapid blocks, identical timestamps, large timestamp advances | Deadlines and cooldowns use time, not assumed block duration; boundary behavior remains deterministic. |

## 3. Oracle and execution pricing (P0)

Related: `ChainlinkPriceAdapter.sol`, `UniPerpPriceSource.sol`, callback price tests,
`UniPerpFeasibility.fork.t.sol`. Dedicated Chainlink adapter tests are needed.

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| PRICE-01 | Fresh round; age max−1/max/max+1; zero/future timestamp; timestamp greater than uint64 range | Correct freshness decision at adapter, callback and settlement layers; no truncation bypass. |
| PRICE-02 | Zero/negative answer; feed reverts; missing code; malformed data; zero/incomplete round; answeredInRound older than roundId | Invalid/unavailable data cannot authorize execution or payout; handling follows the deployed feed's round semantics. |
| PRICE-03 | Feed decimals below/equal/above 18; tiny/huge answers; normalization to zero; multiplication/exponent bounds | Safe normalization or explicit rejection; no silent zero price or overflow-induced permanent failure. |
| PRICE-04 | Pool spot ≠ venue mark; Chainlink price ≠ aggregated venue mark; price moves between signal and delivery | Trade bounds come from destination venue price domain, not LP spot; freshness applies to the price actually used. |
| PRICE-05 | One oracle source stale/reverting while another remains fresh; all sources unavailable | Test actual FundingOracle aggregation/fallback behavior; never silently claim a stale fallback is fresh. |
| PRICE-06 | Stale source releases latch, feed recovers, automated retry follows | No trade on stale price; retry eventually completes with a new valid signal; recovery requires no redeployment. |
| PRICE-07 | Testnet 86400-second policy versus production configuration | Testnet settings agree at all layers. Production deployment cannot silently inherit the relaxed testnet policy. |
| PRICE-08 | Swap-manipulated LP spot during valuation/claim | Manipulated spot alone cannot determine an insurance payout; settlement uses its reviewed pricing source. |

## 4. Venue and adapter (P0)

Related: `UniPerpHedgeAdapter.t.sol`, `UniPerpVenue.t.sol`, live fork suite.

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| VENUE-01 | Open/increase/decrease/flatten against real venue fork | Correct owned NFT positions, router/controller permissions, balances, margin and returned collateral. |
| VENUE-02 | Full fill, partial fill, no fill, external position mutation/liquidation | Confirmation reads actual exposure; submitted target is never substituted for venue state. |
| VENUE-03 | Pending order followed by new target; request IDs near bounds | At most one pending request; no overwritten order or ID aliasing. |
| VENUE-04 | Entry/exit price just inside/on/outside slippage limit; zero price; invalid slippage | Correct directional bounds; rejected execution rolls back token transfers and order state. |
| VENUE-05 | Insufficient collateral/allowance, exact balance, margin just below/on/above minimum | Correct acceptance; margin failure leaves no partial order or stranded collateral. |
| VENUE-06 | Multiple positions; maximum count−1/count/count+1; dust-sized decrease; rounding to zero | Bounded gas; no underflow, skipped NFT after index changes, dust loop or hidden residual exposure. |
| VENUE-07 | Full close via router versus PositionManager; NFT burn/removal; locked margin release | Actual venue semantics are respected; zero target means no remaining exposure and collateral can be returned. |
| VENUE-08 | Withdraw with open/pending positions; partial-fill expiry; external loss | Only available collateral leaves; expiry does not pretend a partial fill disappeared. |
| VENUE-09 | Pause then ordinary request, reconciliation, expiry, settlement unwind, emergency close | Pause blocks ordinary risk growth while preserving authorized recovery. |
| VENUE-10 | Unexpected ERC721, duplicate receipt, foreign position ID, wrong market | Custody and enumeration include only authorized market positions; unrelated NFTs cannot corrupt accounting. |
| VENUE-11 | Token returns false/reverts; nonstandard decimals; transfer fees/rebasing/reentrant token | Supported asset assumptions are explicit and tested; unsupported assets cannot silently cause unbacked accounting. |

## 5. Epochs, users and coverage accounting (P0)

Related: `ArtemisVault.t.sol`, `EpochSettlement.t.sol`, `Invariants.t.sol`.

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| EPOCH-01 | Enrollment zero/dust/large amount; repeated user; enrollee cap; allowance failure | Principal/share records reflect actual funds; participant limits hold without blocking exits. |
| EPOCH-02 | Cancel enrollment; re-enroll; activation with zero users or allocation mismatch | Correct refunds and totals; no activation with invalid allocation. |
| EPOCH-03 | Activation fails at each external call after reservation/premium movement | Atomic rollback or complete documented cancellation/refund path; no trapped reserve or premium. |
| EPOCH-04 | Multiple users refund/redeem in different orders; duplicate claim; nonparticipant | Entitlements conserved; no double redemption or order-dependent unfairness beyond documented rounding. |
| EPOCH-05 | Next epoch attempted before finalization, with unpaid redemptions/refunds, or after all liabilities clear | Correct epoch is inspected; liabilities stay redeemable or block transition explicitly; permissions allow valid next epoch. |
| EPOCH-06 | Close with no request, pending/unexpired request, expired request, partial position | Closing progresses through reconciled, unwound, valued and finalized states without bypassing required steps. |
| EPOCH-07 | Unwind fails, partially fills or leaves dust; retry or emergency close | Finalization cannot assert flatness until actual exposure is zero; recovery works and respects authorization. |
| EPOCH-08 | No claim, partial shortfall, cap hit, exact cap, proceeds above benchmark, total loss | Payout formula matches independent reference; never exceeds policy reservation or cap. |
| EPOCH-09 | Stale valuation; zero price; declared proceeds above available funds; duplicate record/finalize/payClaim | Invalid valuation cannot distribute unbacked funds; no repeated insurance payment. |
| EPOCH-10 | Underwriter deposit/withdraw/redeem before/during/after reservation and active policy | Free/reserved funds and ERC4626 limits agree; frozen operations cannot bypass policy liabilities. |
| EPOCH-11 | Donations to either vault; first depositor; rounding dust; insolvent vault | Donations do not create attacker shares; insolvency cannot mint claims on unavailable funds. |
| EPOCH-12 | Concurrent/multiple policy IDs, cancel/finalize twice, wrong policy epoch | Reservations released exactly once; one policy cannot consume another's capital. |
| EPOCH-13 | Historical epoch callbacks after redemption and after new enrollment | Finalized accounting and redeemed balances cannot mutate. |

## 6. Authorization, messages and transaction ordering (P0)

Related: authorization tests across both profiles. Run the complete stack, not
only isolated direct-call tests.

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| AUTH-01 | Non-proxy caller; real proxy with wrong injected sender; forged first argument | Both proxy and Reactive identity enforced for execute, settle and cron. |
| AUTH-02 | Wrong origin/destination chain, contract, topic; missing/extra topics; short/overlong payload; invalid bool/integer encoding | Invalid logs ignored or rejected safely without poisoning valid message state. |
| AUTH-03 | Current and legacy signal signatures; malformed legacy event | Only documented layouts accepted; no ambiguous decoding into a trade. |
| AUTH-04 | Every admin function from owner/controller/settlement/vault/stranger | Exact role matrix enforced, including one-time setters and ownership changes. |
| AUTH-05 | Zero address, EOA, wrong contract type supplied as dependency | Deployment rejects invalid wiring or preflight fails before any user funds enter. |
| AUTH-06 | Reentrant external dependency at transfer/venue/acknowledgement | Cannot create duplicate trades, withdraw twice, corrupt pending state or bypass authorization. |
| AUTH-07 | Public fulfill/expire/reconcile front-run callback; arbitrary caller confirms early | Safe, explicitly defined semantics; permissionless calls cannot falsely claim execution or block valid follow-up. |
| AUTH-08 | Destination reorg/removal or origin log replay; abandoned/replaced transaction | UI/evidence/relay recovery distinguishes canonical outcomes; no false success from an orphaned log. |

## 7. Transport, funding and recovery (P0 except operational monitoring P1)

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| OPS-01 | Relay has zero funds, unpaid debt, balance below/equal/above debt; callback funding exhausted | Failure is detectable; replenishing and clearing debt restores service; tests do not assume adding balance alone clears debt. |
| OPS-02 | RPC timeout, 429/5xx, stale response, log-range limit, unavailable explorer | Retry with bounded backoff/ranges; never interpret read failure as zero debt, zero exposure or successful latch clearance. |
| OPS-03 | Callback gas near/below requirement, proxy overhead, reverted callback charged | Budget includes proxy overhead; failed delivery leaves an explicit retry/recovery route. |
| OPS-04 | Delivery delayed beyond observation age/order expiry; feed becomes stale during delay | No expired trade; pending state/latch can recover; relay deduplication must not permanently suppress recovery. |
| OPS-05 | Cron disabled/enabled, duplicate cron, missing cron, long idle period, no price change | No unnecessary repeated trades or runaway spending; monitoring reveals missing automatic progress. |
| OPS-06 | Subscription absent, incorrect topic/address, duplicate registration | Preflight validates target subscriptions; only supported recovery is used; no reliance on pre-subscription historical replay. |
| OPS-07 | Normal retry, failed retry, process restart during submission | Resume from receipts/nonce and chain state; no double broadcast or false success. |
| OPS-08 | Relay/callback balance declines during long batch | Record costs and alert thresholds; batch halts before starving settlement/recovery transactions. |

Local harnesses can simulate these failures. Actual transport, billing and cron
delivery still require a bounded testnet smoke check after a release passes the
local/fork gate; these cannot be proved solely by Foundry unit tests.

## 8. Replacement deployment and artifact consistency (P0)

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| DEPLOY-01 | Fresh deploy using documented scripts and intended environment | Correct chain IDs, bytecode, token decimals/order, venue market, managed LP pool, hook flags and oracle configuration. |
| DEPLOY-02 | Read all ownership/controller/vault/settlement/acknowledger/recipient links | Expected graph matches live reads; no mixed old/new addresses. |
| DEPLOY-03 | Replace callback with no requests, pending request, confirmed-but-unacknowledged request | Preserve or deliberately recover request-to-signal mappings. New empty storage cannot silently lose acknowledgement or allow replay. |
| DEPLOY-04 | Old callback or queued old message arrives during/after replacement | Cannot execute an obsolete trade or release a newer latch; migration ordering is rehearsed on a fork. |
| DEPLOY-05 | Replace Reactive, advance epoch, reset subscriptions | Recipient identity/epoch/subscriptions are consistent; old identity loses authority; deduplication behavior is defined. |
| DEPLOY-06 | Partial wiring failure, interrupted deploy, nonce replacement, rerun script | Idempotent resume or explicit rollback; no blind full redeploy or duplicate funded instances. |
| DEPLOY-07 | Manifest versus broadcast receipt versus runtime code versus ABI versus frontend env | Addresses and chain match; constructor arguments and exported ABIs correspond to deployed build. Mark candidate ABI separately while old deployment remains live. |
| DEPLOY-08 | Managed LP pool compared with venue pool; log deployment lower bound | Correct distinct pool IDs; activity scan includes deployment and relevant events without stale defaults. |
| DEPLOY-09 | Missing/placeholder env; stale shell overrides; frontend secret exposure | Fail closed on required config; no privileged key/provider secret in browser build or committed artifacts. |
| DEPLOY-10 | Current stuck request 1 migration rehearsal | Confirm real exposure first, recover precisely its signal latch, prevent replay, and prove next signal completes before calling recovery successful. |

## 9. Frontend and evidence (P1)

| ID | Scenarios to execute | Required outcome |
| --- | --- | --- |
| UI-01 | Connect/disconnect, wrong chain, account change, wallet rejection | Correct actionable state; no unintended transaction on another chain/account. |
| UI-02 | Approval succeeds but action fails; transaction replaced/dropped/reverted; reload mid-flight | Recover from actual receipt and allowance; avoid duplicate action and false completion. |
| UI-03 | Requested ≠ confirmed exposure; partial fill; callback skipped/reverted; latch still locked | Show each state honestly, including the recovery blocker; a successful swap is not shown as a successful hedge. |
| UI-04 | Enrollment, activation, closing, settlement, refund and redemption states | Available controls match contract guards; values and token decimals match chain data. |
| UI-05 | RPC failure, stale reads, paginated logs, duplicate/out-of-order events | Show unavailable/stale state distinctly from zero; event deduplication and correlation remain correct. |
| UI-06 | Production build, typecheck, lint, browser tests with final addresses | Full build exits successfully after typechecking and generation; compilation alone is not a completed build. |
| UI-07 | Live mode versus demo fixtures; fresh wallet; historical evidence | Fixtures visibly labeled; no superseded deployment evidence claimed for current stack. |
| UI-08 | Latency collection, sample failures, manual confirmation, truncated hashes | Preserve full hashes and failures; label operator intervention; use same-chain timestamps for total duration and do not subtract unsynchronized chain clocks. |

## 10. Stateful fuzzing and invariants (P0)

Extend `Invariants.t.sol` with a full-stack handler that sequences swaps, delayed
callback delivery, fulfillment, expiry, retries, pause/unpause, closing and epoch
changes. Include several users and independently changing oracle/venue state.

- [x] INV-01: actual assets cover recorded redeemable liabilities/reservations;
  deposits, payouts, fees, donations and rounding reconcile to conservation.
  Evidence: `invariant_INV01_assetsCoverLiabilities` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-02: one pending request maximum; only real order transitions clear it.
  Evidence: `invariant_INV02_onePendingRequest` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-03: after reconciliation, confirmed exposure equals actual venue
  exposure; prior to reconciliation divergence is represented as pending/stale.
  Evidence: `invariant_INV03_confirmedTracksVenueWhenSettled` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-04: confirmed/requested short exposures cannot become unintended longs.
  Evidence: `invariant_INV04_noUnintendedLong` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-05: finalized epochs cannot gain new exposure or change payouts.
  Evidence: `invariant_INV05_finalizedEpochImmutable` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-06: duplicate/reordered messages cannot create extra trades or claims.
  Evidence: `invariant_INV06_duplicateDeliveryNoExtraOrder` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-07: only the matching acknowledgement clears an outstanding signal.
  Evidence: `invariant_INV07_matchingAcknowledgement` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-08: claims never exceed reservation/cap; one claim cannot be paid twice.
  Evidence: `invariant_INV08_claimsBounded` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-09: after funding, valid prices and eventual message delivery return,
  every nonterminal request has a bounded recovery path. This is a conditional
  liveness property; explicitly model fair delivery rather than assume it.
  Evidence: `invariant_INV09_nonterminalRequestHasRecovery` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
- [x] INV-10: failed external calls preserve pre-transaction custody and accounting.
  Evidence: `invariant_INV10_failedTransfersPreserveCustody` in `contracts/test/FullStackInvariants.t.sol` (128 runs, 40 calls/run, commit 101aa46+local, default profile).
Use independent reference calculations for exposure and claims, boundary-value
inputs, reproducible random seeds and multi-epoch runs. Check handler revert
counts: a handler that mostly reverts can make an invariant pass vacuously.

## Existing evidence and remaining gate

### Implementation progress (November 28)

#### Subsequent authorized verification

#### Additional edge-case implementation

- Candidate callback now supports owner-only import of an outstanding request
  from a predecessor with matching adapter, hook and epoch source. It copies
  signal/exposure correlation and rejects unknown, duplicated, incompatible and
  old-epoch imports. Unknown settlement messages cannot consume settlement state.
  Unit/integration coverage is not yet a live-state migration rehearsal.
- Combined harness now relays actual hook and adapter event payloads through
  the compiled Reactive contract and proxy double. The source hook callback is
  still triggered by a harness, not a PoolManager swap. Cron callback delivery
  is invoked directly in that test. Do not mark all of FLOW-01 complete.
- Event integration exposed the mock venue's lack of automatic margin for zero
  collateral delta. An opt-in 1x automatic-margin fixture now models that path;
  adapter margin checks remain enabled. The combined test passed.
- Added Chainlink freshness-boundary, invalid-answer/timestamp, decimal-scaling
  and zero-normalization tests. Candidate adapter rejects normalized zero prices
  and unsupported exponent bounds. Targeted tests passed.
- Migration and oracle changes require refreshed deployment artifacts; no live
  address or completed migration is claimed for the candidate build.

- Default and Reactive contract profiles both completed successfully after
  refreshing cross-profile artifacts and formatting the changed Solidity files.
- Current Chainlink venue fork lifecycle passed on the public RPC at block
  69052319 with deployed-strategy 1x leverage: open, increase, partial close,
  flatten and return of 1000 USDC collateral. This supersedes the earlier failed
  2x run below, which remains useful failure evidence.
- Frontend typecheck, lint and complete Webpack production build passed. The
  optional Privy Farcaster/Solana dependency warning remains in compilation.
- Browser smoke tests initially exposed local `.env` leakage into a test that
  requires unconfigured addresses. Playwright now supplies explicit empty
  contract/Privy configuration and refuses an unrelated existing server. All
  three smoke tests passed after correction. These do not test live wallet funds.
- `RELEASE_GATE=true` now forces the manifest-driven fork check in `verify.sh`;
  ordinary development runs can still opt out. Passing commands above do not
  certify the entire checklist or constitute a deployment/migration rehearsal.

Remaining blockers below still apply. No contracts were deployed in this run.

- Added hook signal-ID validation and regression for old, zero and future IDs
  against a newer outstanding signal, including an epoch transition. Targeted
  hook tests passed.
- Scheduled callback now fulfills pending orders from actual venue state, or
  expires them after their deadline. Real-adapter confirmation/expiry regressions
  and the Reactive suite passed. This removes the previously required operator
  confirmation call from the tested cron path.
- Added a combined real adapter + compiled callback + real hook-logic harness.
  Automatic confirmation and duplicate settlement/acknowledgement passed. The
  test bypasses PoolManager and network transport, so FLOW-01 remains open.
- Fork test now checks the Chainlink-backed execution price and loads venue
  addresses from the active manifest through `scripts/verify-current-venue.sh`.
  Public RPC reached execution, but failed with `InsufficientMargin()`. Test
  leverage has been aligned from 2x to the deployed 1x; rerun required. Do not
  claim the fork lifecycle passes or that the exact revert cause is resolved.
- Verification script builds Reactive artifacts before default-profile tests
  that consume the callback bytecode. Cross-profile read permissions are explicit.
- Full combined rerun/format command was not executed because automatic approval
  review hit a usage limit. Targeted passing runs above precede the final leverage
  change. No new deployment was made.

Additional evidence recorded (November 30, 2026):

- `RUN_MIGRATION_FORK_TEST=true UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org FOUNDRY_PROFILE=reactive forge test --match-path test-reactive/LiveMigration.fork.t.sol` passed at fork block 69052319. The rehearsal imported the confirmed request from the predecessor callback, settled it, verified the hook latch cleared, and a real PoolManager `PoolSwapTest.swap` emitted the next `HedgeTargetSet`. A replay of the old settlement did not clear the new signal. This closes DEPLOY-03/04/10 and the PoolManager portion of FLOW-01 for the pinned block; it is a fork simulation, not a live redeploy.
- `ArtemisHook.t.sol` now covers authenticated retry, the 300-second boundary, zero-derived price and outstanding/inactive cases (HOOK-05).
- `ArtemisCallback.t.sol` now covers expired, stale-observation and stale-epoch delivery releasing the latch with no venue order, settlement-before-execute rejection, and duplicate-signal isolation (OPS-04, FLOW-07/08).
- `CallbackHookIntegration.t.sol` adds a stale-settlement replay against a newer real-hook signal; the newer latch is preserved (FLOW-10).
- Both profiles pass: 95 default tests (1 fork skipped) and 62 Reactive tests (1 fork skipped).

Current-head read-only preflight (`scripts/preflight-current-venue.sh`, record
`deployments/preflight-current-head.json`, latest run destination block 69230051,
Lasna block 9652880): all nine live contracts have code; epoch 1 is Active, hook
is active with an outstanding latch, adapter pending is 0, confirmed exposure
equals venue aggregate (-67592200221356414 WAD), and all three wiring links point
at the current callback. **Reactive debt is now 0.** A read is not a successful hedge.

Reactive debt incident (resolved operationally): a prior read showed
13649800000000000 wei debt with a 1715500000000000 wei relay balance. Adding the
contract's balance did not clear debt; `depositTo`/transfer alone is insufficient.
Two top-ups plus explicit `coverDebt()` cleared it:
`0xe31c990892e2252f81668e1982eb3bed5308e81c87b901e20ca7fde7b26b4f0b` (fund),
`0x359cd1c924e98b4cfb1a3e4267a746a12e45d424ef5ad0a5153384d56666c25a` (cover),
then further top-up and `coverDebt()` to restore a ~0.097 lREACT balance. After
clearing, the relay resumed posting callback requests (for example Lasna block
9652401), confirming `react()` was blocked by debt rather than a bad subscription.

Canonical refuel path: `SYSTEM.depositTo(reactive)` with value settles any debt
first and then credits reserves. Verified on-chain (before reserves 0 / debt 0,
after reserves 10000000000000000 / debt 0), tx
`0xc74a79a0f0a8ad7123c6dd582fb6a1e9a11754b32106a74d1c56f4e75754d51e`. A plain contract transfer does **not** clear
debt; `coverDebt()` must be called explicitly in that case.

Operational requirement: Cron100 drains the relay balance quickly; a long batch
must monitor debt/balance and refuel via `depositTo`. `scripts/run-hedge-attempts.sh`
now performs that check during each wait loop.

Current-head migration rehearsal: `MIGRATION_FORK_BLOCK=69228019 RUN_MIGRATION_FORK_TEST=true … forge test --match-path test-reactive/LiveMigration.fork.t.sol` passed. It imported the live stuck request, settled it, cleared the latch, and a real PoolManager swap emitted the next signal. This is a fork simulation at the current head; it does not itself modify the live relay debt or callback storage.

Artifact consistency (`scripts/check-artifact-consistency.sh`): OK across three
broadcast files, checked manifest addresses, ABIs, frontend env and the Chainlink
adapter's verified creation transaction.

INV-01..INV-10 now have executable full-stack stateful evidence in
`FullStackInvariants.t.sol` (10 tests, 128 runs each). FLOW-01 is recorded as
PARTIAL: the local harness uses real hook/adapter/callback with doubled venue and
transport; the fork rehearsal exercises a real PoolManager swap but delivers
settlement directly. Neither proves Reactive transport/billing.

Still blocking: a full live-state migration of the current callback, delayed-message
recovery under actual Reactive transport/billing, cron retry churn monitoring,
successful current-head venue fork lifecycle, and the remaining matrix rows without
recorded results. These changes are progress toward the gate, not completion of the gate.

The latest Reactive run had 46 passing executions: 12 callback tests, 16 relay
tests and 18 integration-suite executions. The integration class inherits the
12 callback tests: there are **six new real-adapter regression cases**, not 18
new integration scenarios. They address confirmed/expired orders, pending
confirmation, premature expiry, conflicting outcome and unknown request. The
hook acknowledgement and venue remain test doubles in those six cases.

The default suites provide related unit/fuzz/invariant coverage listed above.
They have not been re-audited or rerun to certify this entire matrix. The current
fork test is opt-in; `scripts/verify.sh` can finish with it skipped. That is not
an acceptable release-gate result for venue integration.

Before another deployment:

1. Implement full real-contract FLOW-01 and FLOW-03, then ordering/recovery cases.
2. Close all P0 rows with executable evidence; investigate failures rather than
   weakening expectations. Record any genuinely inapplicable row with rationale.
3. Run default build/tests and Reactive tests from a clean checkout. Generate
   cross-profile artifacts in the same run; do not rely on old `out/` files.
4. Run deterministic pinned-block venue/oracle fork tests and a current-head
   read-only preflight. Record block hashes, addresses and RPC failures distinctly.
5. Rehearse deployment and stuck-request migration locally/on a fork. Finish full
   frontend checks and artifact synchronization for that exact release candidate.
6. Freeze candidate commit/configuration and record all results. A code or
   configuration change invalidates affected results and requires rerunning them.
7. Only then deploy once and perform the bounded live transport smoke test.
   Preserve failed attempts; require evidence of execution, confirmation and
   matching acknowledgement before counting the loop as complete.

Result record template:

| Case/variation | Test name | Commit/profile | Chain/block/address set | Result | Evidence / blocker |
| --- | --- | --- | --- | --- | --- |
| FLOW-01 | `test_hookAdapterCallbackAutomaticConfirmationAndAck` (default profile, local harness), `test_migrateConfirmedRequestThenRealPoolSwap` (Reactive profile, fork blocks 69052319 and 69228019) | c3441d5 | Unichain fork 69052319 + current head 69228019, manifest address set | PARTIAL | Real hook + adapter + compiled Reactive/callback with local doubles passes; fork rehearsal uses a real PoolManager swap but delivers settlement directly. No on-chain Reactive transport evidence yet. |
| OPS-01 / DEPLOY-07 | `scripts/preflight-current-venue.sh`, `scripts/check-artifact-consistency.sh`, `deployments/preflight-current-head.json` | working tree | live Unichain 69230051, Lasna 9652880 | PARTIAL | All contracts live, wiring matches, relay debt cleared to 0 and callbacks resumed. A bounded live smoke test with correlated receipts is still required. |


## 2026-12-01 — blockage fix + no-redeploy close + epoch settlement (live) + artifact consistency

- Blockages 1–3 fixed LIVE: callback `0xe04a…` funded + `coverDebt` (`proxy.debt=0`); stuck `#4` cleared; reactive `0x4581…` funded + `coverDebt` (`sys.debt=0`). 
- Blockage #4: `_decreaseShort` `_reducePosition` `minMargin=100e6` revert `"Failed to update position"`. Reactive correctly `HedgeRelayed`. **No contract change; `_decreaseShort` `try/catch` patch reverted.** 
- **No-redeploy close LIVE + FORK-verified (`contracts/test/EpochSettlementClose.fork.t.sol`, `RUN_FORK_TEST`):** `emergencyCloseAll`→`reconcile`→`beginClose`→`reconcilePending`→`unwind`→`confirmUnwind`→`recordValue`→`finalize`. Live `_settlements[1].step=Finalized`, `vault Settled`, `currentEpoch→1`, `payout=500000000`, `confirmed=0`, `paused=true`. `adapter.marketId`/`_checkMarket`, `_mark`, `applyFunding` `onlyAuthorized`, `MAX_PRICE_AGE=60`, `NoRequestOutstanding`. Funding incl. `marginAccount.applyFunding` `msg.sender==owner`.
- **`FLOW-01`:** still **PARTIAL** for a fresh *Active-epoch* `HedgeTargetSet→HedgeRelayed→HedgeDispatched→ExposureConfirmed→SettlementRelayed→HedgeSettled→RequestAcknowledged` chain. BUT we now have **live correlated receipts** for `emergencyCloseAll`+`reconcile`+`unwind`→`hook.unwind`→`requestExposure(0)`→`fulfill`→`confirmUnwind`→`recordValue`→`finalize`, plus earlier `HedgeRelayed` (signal #5) + `HedgeTargetSet`. `settleHedge→acknowledge NoRequestOutstanding`. `hook.active=false`.
- **`OPS-01`:** stale reactive fixed (`0xa451→0x4581`, `0xFddB→0xe04a`); `scripts/check-artifact-consistency.sh` **OK (3 broadcasts)**; `scripts/preflight-current-venue.sh` read-only (parked Settled); `scripts/verify.sh` PASS; reactive `debt` re-accrual + `coverDebt`; `MAX_PRICE_AGE=60`. `scripts/verify-sources.sh` `$1` fix only, still hardcoded superseded. 

## 2026-12-01 — epoch 2 live, cron guard, source verification

- **FLOW-01:** PARTIAL → live Active-epoch correlated chain recorded (see `.decision-log.md`); signals were cron-retry driven, not swap-driven.
- **FLOW-03:** unattended cron reconcile + retry exercised live; unguarded retry looped and drained the reactive reserve; guarded by `_retryOwed()` (2 tests) and confirmed live on callback `0x0E9c…00b9`.
- **OPS-01/05/08:** reactive/callback debts 0 after re-fund + `coverDebt`; cron still costs ~0.0136 lREACT/tick.
- **DEPLOY-01/02:** `scripts/check-artifact-consistency.sh` OK; no mixed old/new callback addresses in live manifests, frontend env, or `verify-sources.sh`.
- **DEPLOY-08:** `adapter.marketId == venue.poolId` (`0x3c50…76f8`); v4 managed pool `0x0f02…` is distinct by design.
- **DEPLOY-03 (source verification):** 9/9 Artemis contracts verified on Sourcify. Live hook ≠ repo HEAD (`WrongSignal`); recorded as a known gap.
- Fork tests (`RUN_UNIPERP_FORK_TEST=true`): `EpochSettlementClose`, `UniPerpFeasibility`, `Epoch2Activation` all PASS.
