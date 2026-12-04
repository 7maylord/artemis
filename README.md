# Artemis

Artemis is a managed Uniswap v4 LP strategy on Unichain Sepolia. It pairs a
concentrated ETH/USDC position with an automatic short hedge and a capped
underwriter reserve that covers a defined residual shortfall at settlement.

The system is contracts + a static frontend + external infrastructure. There is
no Artemis backend, no database, no server-side signing, and no privileged key in
the browser. Chain state and the venue are authoritative for everything the UI
shows.

**Status (testnet only, mock assets):** epoch 3 is `Active` with a confirmed
`-0.0857 ETH` short on the venue; all nine Artemis contracts are verified on
Sourcify; the Reactive Omni relay and callback drive the hedge unattended. See
[Live deployment](#live-deployment); follow-up work is in
`docs/future-implementation-plan.md`.

## What it does

1. LPs enroll USDC in batches. Underwriters deposit USDC into an ERC-4626 vault.
2. Activation fixes the participant set, allocates capital between the LP
   position and hedge margin, reserves the full policy maximum, and arms the
   signal hook on a dedicated v4 pool.
3. Swaps in that pool produce a bounded, absolute-target hedge signal. Reactive
   Omni relays the signal to Unichain Sepolia, where a callback asks the hedge
   adapter to open/change/close a short on UniPerp.
4. At epoch close, ordinary signals are halted, the hedge is flattened, proceeds
   are observed once, the HODL-relative shortfall is covered up to the policy
   cap, and both LPs and underwriters pull their redemption.

The current defaults are explicit assumptions, not validated economics:

| Parameter | Default |
|---|---|
| Hedge ratio | 65% of managed ETH exposure |
| Residual coverage | 35% of the shortfall |
| Maximum payout | 5% of entry capital |
| Enrollment premium | 25 bp, collected at activation |
| Drift band / cooldown | 200 bp / 60 s |

They are configurable in the contracts and should be scenario-tested before any
real capital is used.

## Components

| Contract | Responsibility |
|---|---|
| `ArtemisVault` | Batch enrollment, epoch state machine, nontransferable share accounting, staged activation, pro-rata redemption |
| `ArtemisHook` | Signal-only v4 hook; range-aware ETH exposure, drift band, cooldown, outstanding-request latch, zero-target unwind |
| `UniPerpHedgeAdapter` | Hedge request lifecycle: requested/pending/confirmed exposure, deadlines, slippage bounds, margin checks, venue reconciliation |
| `UniPerpVenue` | Real `IHedgeVenue` implementation for UniPerp: collateral custody, ERC-721 position IDs, router/margin mapping |
| `UnderwriterVault` | ERC-4626 USDC vault, reserved maxima, frozen entry/exit while liabilities are active, pending vs earned premiums |
| `EpochSettlement` | Resumable close, one settlement-price observation, capped payout, release of unused reserve |
| `UniPerpPriceSource` | Adapts the live UniPerp mark price to the settlement interface |
| `ArtemisReactive` | Lasna contract that subscribes to origin events and requests destination callbacks |
| `ArtemisCallback` | Destination dispatcher authenticated by the callback proxy and the reactive sender |

Upstream venue logic comes from a pinned UniPerp revision; Artemis-authored code
and modifications are recorded in `DEPENDENCIES.md`.

## Epoch lifecycle

```
Enrolling -> Activating -> Active -> Closing -> Settled
                 \-> Cancelling -> Refunded
```

- `Enrolling`: deposits are escrowed and cancellable; the participant set is not
  fixed yet.
- `Activating`: shares and terms are snapshotted; margin is committed; the hook
  is armed. A failure here enters `Cancelling`/`Refunded`.
- `Active`: no new LP inflows, no receipt transfers, no early exits.
- `Closing`: ordinary hedge signals are halted. Settlement reconciles pending
  orders, flattens the hedge, and values the holding benchmark.
- `Settled`: distributable proceeds and per-share entitlements stored; users pull
  redemptions. No loop over participants happens at settlement.

## How the hedge signal works

`ArtemisHook` is attached to one managed v4 pool. In `afterSwap` it:

1. reads the pool price from `StateView`,
2. computes the managed concentrated position's ETH exposure with explicit
   token-order and decimal handling,
3. targets `-(exposure × hedgeRatio)`,
4. emits `HedgeTargetSet(epochId, signalId, targetWad, exposureWad, priceWad,
   sqrtPriceX96, timestamp)` only if the drift exceeds the band and the cooldown
   has elapsed.

A new target does not replace an unresolved one. The latest desired target is
kept, and a fresh signal is emitted only after the outstanding request is
acknowledged. `unwind()` emits a zero target and bypasses band/cooldown. No
venue call happens inside the swap callback.

### Time-aware hedge signalling

In addition to the ordinary drift band and cooldown, Artemis supports a separately
configured **critical-drift threshold**. Ordinary drift respects the cooldown;
a materially larger target deviation can request one prompt protective adjustment.
The parameters are bounded and snapshotted for each epoch, so an operator cannot
silently weaken active coverage. This is intended to reduce time unhedged during
sharp inventory shifts, not to promise an execution time.

The activity view and evidence report, for each request, target versus confirmed
exposure, unhedged exposure at the signal and confirmation, and the four
timestamps `origin → react → callback → confirmed`. This makes the value of the
automation auditable as risk reduction rather than merely as a rebalance.

## How Reactive Omni helps

Reactive Network provides cross-chain event handling without an Artemis-run
keeper. The division of labour is:

1. **Subscription.** `ArtemisReactive` on Lasna subscribes through the system
   contract to `HedgeTargetSet` from the hook, `ExposureConfirmed` and
   `ExposureRequestExpired` from the adapter, and Cron100 for scheduled checks.
2. **Filtering.** `react(LogRecord)` rejects calls that are not from the system
   contract, wrong chain/contract/topic, wrong epoch, malformed payloads, stale
   observations, duplicates and replayed logs.
3. **Relay.** It requests a callback via `requestCallbackV_1_0`, reserving the
   first payload argument for the injected reactive-contract address.
4. **Authenticated delivery.** `ArtemisCallback` requires both
   `onlyServiceProvider` (the official callback proxy for chain 1301) and
   `onlyCallbackSender` (the deployed `ArtemisReactive`). Both are immutable.
5. **Execution.** The callback calls `requestExposure` on the adapter; the
   adapter executes an absolute target against the venue and sets confirmed
   exposure only from actual venue state.
6. **Scheduled reconciliation.** Cron100 triggers a destination `reconcile()`
   call; this is the fallback for missed or partial confirmations and makes
   settlement independent of a browser being open.

Cross-chain timing is treated explicitly. Event freshness allows for delivery
latency, order expiry is long enough to survive it, and the callback gas limit
is sized from measurement: `executeHedge` needs roughly 980k gas, the proxy
withholds 80k + 50k for accounting/settlement, and the configured limit is
2.5M. The reactive contract must stay funded with lREACT (the cron costs roughly
0.0136 lREACT per tick); the destination callback holds a small ETH reserve. A failed callback is still charged, so these reserves are
monitored.

### Latency reporting, not an SLA

Reactive Omni's approximate one-second blocks and instant finality describe one
part of the automation path, not the end-to-end hedge time. Origin inclusion,
cross-chain event propagation, callback scheduling, destination inclusion, and
venue execution add their own delay. Artemis therefore reports stage durations
and the end-to-end signal-to-confirmed-exposure duration from recorded testnet
attempts, together with sample size, failures, and clock-comparability caveats.

These figures are testnet observations, **not a production latency SLA**. A
production SLA would require a defined start/end event, an availability or
percentile target, measurement method, scope/exclusions, and a remedy for a
missed commitment; Artemis makes no such promise.

## Coverage and settlement

`UnderwriterVault` reserves the full contractual maximum before activation and
freezes deposits/redemptions while the policy is active (`maxDeposit` and
`maxRedeem` return zero). Premiums are pending escrow until activation succeeds;
a cancelled activation refunds them.

`EpochSettlement` records one settlement-price observation (at most 24 hours old,
the same bound as every other price-age check, because the Sepolia Chainlink feed
updates every ~10 min on average with gaps up to ~75 min) and one realized
proceeds figure. The covered amount is:

```
benchmark        = entryCapital * settlementPrice / entryPrice
shortfall        = max(0, benchmark - realizedProceeds)
covered          = shortfall * coverageBps / 10000
payout           = min(covered, entryCapital * maxPayoutBps / 10000, reserved)
```

Costs, collateral and profits stay distinct. Unused reserve is released only at
finalization. Claims are bounded by the reservation and a policy cannot be paid
twice.

## Quirks and constraints

These are real behaviours discovered while integrating the venue, and the code
handles them explicitly:

- The venue exposes positions as ERC-721 `uint256` token IDs, not plain integers.
  `UniPerpVenue` implements `IERC721Receiver`.
- A full close unlocks **all** of an account's locked margin. One venue account
  therefore serves at most one epoch; the adapter plans partial reductions
  before full closes.
- The router's 100% close leaves the NFT position size unchanged. Flattening
  uses `PositionManager.closePosition(tokenId, markPrice)` instead.
- `getUserPositions` retains burned token IDs. Owned positions are filtered by
  live size before exposure or withdrawal checks.
- The venue enforces a 100 USDC minimum margin, so the deployed venue uses 1x
  leverage for small target sizes.
- The test tokens have permissionless `mint(address,uint256)` with no gates, so
  anyone can fund a test account. They are mock assets with no value.
- The execution-price source uses the venue's Chainlink-backed mark and rejects a
  stale Chainlink round. It has no API key, relayer, or paid payload dependency.
- Very large demo swaps can push a concentrated position out of range and drive
  the pool price to its minimum tick, where the derived `priceWad` rounds to
  zero. The reactive contract correctly skips zero-price signals; use a clean
  pool/epoch for a fresh demonstration.
- Insolvency currently freezes exits and claims and records the state; a full
  pro-rata recovery snapshot is not implemented yet.
- This is a testnet deployment using mock assets. No mainnet deployment of the
  strategy, venue, or Reactive automation is included.

## Live deployment

Single source of truth: `deployments/artemis-unichain-sepolia.json` and
`deployments/reactive-omni-lasna-sepolia.json`. `scripts/check-artifact-consistency.sh`
fails if those, the broadcast receipts, the exported ABIs and
`frontend/.env.example` disagree. Owner/deployer: `0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d`.

**Unichain Sepolia (chain 1301)** — explorer `https://sepolia.uniscan.xyz`

| Contract | Address |
|---|---|
| `ArtemisVault` | `0x3867317b236d8162Eaf5f731208f544549B20920` |
| `ArtemisHook` | `0x1d6EB0C54358823baDBaD71A4F6cA840F1B50040` |
| `UniPerpHedgeAdapter` | `0xbA48e32c771590143d9E46E86a92e3396b2f2C61` |
| `UniPerpVenue` | `0xa0Cee2ae27e944Fe4D7fbDeC01E0bef55F5E7b68` |
| `UnderwriterVault` | `0xAC061839e7660b843B83836156146B01942d2B50` |
| `EpochSettlement` | `0x4e2dE1ff6e485e9141BCe0cCF50a3CA1e355b437` |
| `UniPerpPriceSource` | `0xb99cA4BC0AA34850D4184F5E0122b49f406402C6` |
| `ArtemisCallback` | `0x0E9c9D1d2377A0820DE372537640c864e96d00b9` |
| Callback proxy (Reactive) | `0x775c9B990ADe401060B78D0e98684eEf8d2466C1` |

**Reactive Lasna (chain 5318007)** — RPC `https://lasna-rpc.rnk.dev`

| Contract | Address |
|---|---|
| `ArtemisReactive` | `0x4581BCE8F0BF0593900237Ad4Ac71113559210C7` |
| System contract | `0x8888888888888888888888888888888888888888` |

**Venue and assets (self-deployed UniPerp, mock tokens)** — see
`deployments/uniperp-artemis-owned-unichain-sepolia.json`

| Item | Address / ID |
|---|---|
| Mock USDC (permissionless mint) | `0xFc5699215c669d859B7BCF384e10adf8A17081dE` |
| Mock VETH (permissionless mint) | `0x147BdC1d58f5FF4E48Dd3B178bDc3A7223Fe573b` |
| Uniswap v4 `PoolManager` | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` |
| `PoolSwapTest` (demo swaps) | `0x9140a78c1A137c7fF1c151EC8231272aF78a99A4` |
| UniPerp `MarginAccount` | `0x4AA9d72a0F2d58087Bac7CA4AAde78E64981218f` |
| UniPerp `FundingOracle` | `0xAF0879b0E2C1Ac55a7A0404d43B53B21226FBE5d` |
| UniPerp `PositionManager` | `0x57FB3dFd341Ae391937C38893aAD9cfac0B12503` |
| UniPerp `PerpsRouter` | `0x564618e84A3A79ce3Fa630B338c13B500D75dD1F` |
| Chainlink ETH/USD feed | `0xd9c93081210dFc33326B2af4C2c11848095E6a9a` |
| Managed v4 pool ID (hook) | `0x0f0287670fd2a914aaeebb8351a6219ec3aef997a3794be76e9d64ca3a6c5098` |
| UniPerp market / venue pool ID | `0x3c507c9cb887d7c62bba98fe8d3bdfaafd80ba4977d4f72235898ba7cd2776f8` |

The two pool IDs are distinct by design: the first is the Artemis-managed v4
pool carrying the hook, the second is the UniPerp market the hedge trades.
`adapter.marketId` must equal `venue.poolId` (it does).

Wiring (verified live): `venue.controller = adapter`, `adapter.vault = vault`,
`adapter.controller = callback`, `hook.acknowledger = callback`,
`vault.controller = settlement`, `underwriter.settlement = settlement`,
`reactive.callbackRecipient = callback`.

## Operations runbook

**Activating an epoch** (owner). Order matters:

1. `reactive.setCurrentEpoch(N)` on Lasna **first**. If a signal lands while the
   reactive contract is still on the old epoch it logs `Skipped("wrong epoch")`
   and the hook latch stays set.
2. `vault.enroll` (after USDC approval) → `settlement.arm(N, …)` →
   `vault.stageActivation(…)` → `vault.executeActivation()` →
   `settlement.activate(N)`. `EPOCH=N forge script contracts/script-artemis/ActivateEpoch.s.sol --broadcast --slow` does
   all of step 2 in one script; `contracts/test/Epoch2Activation.fork.t.sol` rehearses
   it on a fork (pinned to the pre-activation block).
3. **Size the managed liquidity so the first hedge clears the venue minimum.**
   The venue requires 100 USDC minimum margin; at 1x leverage and a ~$1,766 mark
   that is ≥ 0.0566 ETH. Epoch 1's liquidity (`158.8e12`) targets only
   −0.0556 ETH and would revert `InsufficientMargin`; epoch 2 uses `317.7e12`
   (−0.1106 ETH). The fork test asserts this floor.

**Funding.** Keep `ArtemisReactive` funded with lREACT and call `coverDebt()`
after a top-up (`react()` is blocked while debt exceeds balance). The cron costs
about 0.0136 lREACT per tick. The callback needs a small ETH reserve at the
callback proxy; a failed callback is still charged.

**Unlatching the hook** (only if a signal was lost). Releasing it needs the
acknowledger: `vault.setHookAcknowledger(owner)` → `hook.acknowledge(lastId)` →
`vault.setHookAcknowledger(callback)`.

**Closing an epoch without redeploying.** `emergencyCloseAll` → `reconcile` →
`marginAccount.applyFunding` → `beginClose` → `reconcilePending` → `unwind` →
`confirmUnwind` → `recordValue` → `finalize` → users `redeem` →
`startNextEpoch`. Fork-verified in `contracts/test/EpochSettlementClose.fork.t.sol`.

**Cron-retry guard.** `ArtemisCallback.scheduledCheck` only calls
`hook.retryLatestTarget()` when confirmed exposure is outside the hook's drift
band of `latestDesiredTarget`. Without that guard the retry re-emitted an
identical hedge every cooldown and drained the reactive reserve. After
finishing a demo, call `reactive.setCronEnabled(false)` to stop the per-tick cost.

## Repository layout

```
contracts/            Foundry project (Solidity 0.8.26) and tests
  src/                Artemis contracts (+ mocks/, interfaces/, libraries/, types/)
  src/uniperp/        Venue price source, Chainlink adapter, open-mint test tokens
  src-reactive/       Lasna reactive + destination callback (Solidity 0.8.29)
  script/             Self-owned UniPerp venue deployment
  script-artemis/     Artemis deploy, epoch activation, demo/trigger scripts
  script-reactive/    Omni reactive + callback deployment
  test/, test-reactive/   Unit, integration, invariant and fork tests
  broadcast/          Latest broadcast per script (evidence; history is in git)
frontend/             Static Next.js 16 app (Privy wallet + viem)
deployments/          Address manifests, exported ABIs (abis/), evidence, preflight snapshot
scripts/              verify.sh, verify-sources.sh, export-abis.sh, preflight and consistency checks
docs/                 fork-demo.md (demo modes), future-implementation-plan.md
```

## Running checks

```bash
pnpm exec playwright install chromium   # once per machine
./scripts/verify.sh
```

This builds and tests both Solidity profiles (including the invariant suites),
checks formatting, and runs the frontend typecheck, lint, static build and
browser wallet-flow tests. Fork tests are opt-in because they need an RPC:

```bash
RUN_UNIPERP_FORK_TEST=true RUN_FORK_TEST=true \
UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org \
CHAINLINK_ETH_USD=0xd9c93081210dFc33326B2af4C2c11848095E6a9a \
forge test --match-contract Fork      # run from contracts/
```

Other scripts:

```bash
./scripts/export-abis.sh              # refresh deployments/abis and its address manifest
./scripts/verify-sources.sh all       # Sourcify; ctor args are read from creation txs
./scripts/check-artifact-consistency.sh
./scripts/preflight-current-venue.sh  # read-only live state snapshot (JSON)
```

`verify-sources.sh` submits Artemis sources only, not upstream venue code. The
hook line verifies only against its `486a499` source (see `docs/future-implementation-plan.md`).

## Frontend

```bash
cd frontend
cp .env.example .env.local
pnpm install
pnpm dev
```

- **Addresses and ABIs.** `frontend/.env.example` carries every live address
  (`NEXT_PUBLIC_*`); `lib/config.ts` parses them and `lib/abis.ts` holds minimal
  ABIs. All six contract ABIs in `lib/abis.ts` were checked against the compiled
  ones in `deployments/abis/` (zero mismatches); re-run `export-abis.sh` and the
  consistency check after any contract change.
- **Reads/writes.** `lib/client.ts` (viem public client with RPC fallback),
  `lib/hooks.ts` and `lib/useArtemis.ts` for chain reads, `lib/actions.ts` for
  user transactions; pages: Overview, LP, Underwriter, Activity, Demo.
- **Onboarding.** The Overview page explains the product to a first-time visitor:
  an interactive *Moon Dial* (`components/MoonDial.tsx`, standard concentrated-liquidity
  math, labelled as an illustration) shows the ETH price risk a plain LP carries versus an
  Artemis LP, an *epoch track* (`components/EpochTrack.tsx`) highlights the live on-chain
  stage ("you are here") and repeats on the LP and underwriter desks, followed by role
  descriptions, the cross-chain hedge path with live target/confirmed exposure, and a glossary.
- **Wallet.** Set `NEXT_PUBLIC_PRIVY_APP_ID` for embedded-wallet login; without it
  the app falls back to an injected wallet. With no addresses configured the UI
  says it cannot establish state instead of showing placeholders.
- The Demo page's mint and swap buttons are manual testnet transactions; they
  create the drift that makes the hook signal and do not replace the unattended
  Omni automation.

## Submission

- **Repository:** https://github.com/7maylord/artemis
- **Deployed contracts:** Unichain Sepolia (1301) and Reactive Lasna (5318007) address tables above; all 9 verified on Sourcify (`scripts/verify-sources.sh`).
- **Full loop, epoch 3, started by a swap (Unichain Sepolia 1301 blocks 69467940 to 69467961, Lasna 5318007 blocks 9871886 to 9871903, about 21 seconds end to end):**

| Step | Chain / block | Tx |
| --- | --- | --- |
| Origin swap in the managed pool; hook emits `HedgeTargetSet` | Unichain 69467940 | `0xb2926701b700b283fe2ed2d46a73ec389cb3e2f0c50500a7b850ffb9742dcef6` |
| Reactive `react()`: `HedgeRelayed` | Lasna 9871886 | `0xce078c3a7604bbcf3749dd6bce52301d012da66b0707c529ac72d1dbf1f49307` |
| Destination callback: `ExposureRequested` + `HedgeDispatched` | Unichain 69467943 | `0x8cb7c5b99be59ab4e210b8deebc49b2620889a3f42157c81827e32df29e435f9` |
| Reactive cron check relayed | Lasna 9871901 | `0x860d8e17325110b15ae4207fdef09efdcdf2d3c16a4e9561a3a298c5a037c0f0` |
| Venue confirms: `ExposureConfirmed` (-0.0857 ETH) | Unichain 69467959 | `0xa8c57e02cf3fefd2005b9a8ff7005d3d35f7b430b8a66b01ac0bda09336babb3` |
| Reactive `react()`: `SettlementRelayed` | Lasna 9871903 | `0x5350b38c5324a1018a08ac74dd42d07e4bd9ad8cc1fc6557a21c4415a1dd0bbf` |
| Hook acknowledged: `RequestAcknowledged` + `HedgeSettled` | Unichain 69467961 | `0x94fc71788aa35dd3b249cedf84a528fdb6c797e4187d55ae76f809300d0f8826` |

  The venue confirmation lands through the scheduled check, so the confirm step
  is cron-timed rather than inside the swap transaction.
- **Demo video (under 3 minutes):** add link here.

## Evidence

- `deployments/evidence.md` — a historical verified hedge attempt with linked
  transactions, gas and cross-chain timing caveats (not attributable to the
  current deployment). `scripts/collect-attempt.sh` assembles the same fields.
- The Submission table above — the live epoch-3 swap-driven hedge chain with block numbers.
- `deployments/preflight-current-head.json` — read-only live snapshot.
- Latest broadcast per script is under `contracts/broadcast/`.

The 24-hour Chainlink freshness window is testnet-only; do not reuse it for
mainnet. The deployment uses Chainlink's on-chain ETH/USD feed, so it needs no
Pyth key, relayer or paid update transaction.
