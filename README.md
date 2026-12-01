# Artemis

Artemis is a managed Uniswap v4 LP strategy on Unichain Sepolia. It pairs a
concentrated ETH/USDC position with an automatic short hedge and a capped
underwriter reserve that covers a defined residual shortfall at settlement.

The system is contracts + a static frontend + external infrastructure. There is
no Artemis backend, no database, no server-side signing, and no privileged key in
the browser. Chain state and the venue are authoritative for everything the UI
shows.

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

### Time-aware hedge improvement

The submitted baseline uses one drift band and cooldown. Artemis uses a separately configured **critical-drift threshold**: ordinary
drift continues to respect the cooldown, while a materially larger exposure
deviation can request one prompt protective adjustment. Parameters are bounded
and snapshotted for each epoch, so an operator cannot silently weaken active
coverage. This is intended to reduce time unhedged during sharp inventory shifts,
not to promise an execution time.

The activity view and evidence report, for each request, target versus
confirmed exposure, unhedged exposure at the signal and confirmation, and the
four timestamps `origin → react → callback → confirmed`. This makes the value of
the automation auditable as risk reduction rather than merely as a rebalance.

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
2.5M. The reactive contract is funded with 5 lREACT; the destination callback
holds 0.01 ETH. A failed callback is still charged, so these reserves are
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

> **Deployment note:** the source version that records exact signal-time exposure
> changes the Reactive callback payload and callback event ABI. The addresses in
> `deployments/` describe the prior testnet deployment; deploy and rewire a new
> `ArtemisReactive` and `ArtemisCallback` pair before using this metric in a live
> demo, then regenerate the ABI manifest and update the frontend environment.

## Coverage and settlement

`UnderwriterVault` reserves the full contractual maximum before activation and
freezes deposits/redemptions while the policy is active (`maxDeposit` and
`maxRedeem` return zero). Premiums are pending escrow until activation succeeds;
a cancelled activation refunds them.

`EpochSettlement` records one settlement-price observation and one realized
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

## Repository layout

```
contracts/            Foundry project (Solidity 0.8.26) and tests
  src/                Artemis contracts
  src/uniperp/        Open-mint venue tokens, price source
  src-reactive/       Lasna + callback contracts (Solidity 0.8.29)
  script-artemis/     Deployment and demo scripts
  script-reactive/    Omni deployment scripts
  test/, test-reactive/
frontend/             Static Next.js 16 app (Privy wallet + viem)
deployments/          Addresses, blocks, hook salt, evidence references
docs/                 Demo-mode notes
scripts/verify.sh     Reproducible checks
DEPENDENCIES.md       Pinned revisions, licenses and provenance
```

## Running checks

```bash
pnpm exec playwright install chromium   # once per machine
./scripts/verify.sh
```

This builds and tests both Solidity profiles (including the invariant suites),
checks formatting, and runs the frontend typecheck, lint, static build and
browser wallet-flow tests. The UniPerp fork test is opt-in
because it needs an RPC endpoint:

```bash
RUN_UNIPERP_FORK_TEST=true \
UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org \
./scripts/verify.sh
```

Source verification and ABIs:

```bash
./scripts/export-abis.sh
./scripts/verify-sources.sh all
./scripts/verify-sources.sh lasna
```

`export-abis.sh` writes current ABIs and an address manifest to
`deployments/abis/`. `verify-sources.sh` submits Artemis sources to Sourcify
where supported; it does not verify upstream venue code.

The Demo page's mint and swap buttons are manual, user-driven transactions on
testnet with mock assets. They create the drift that makes Reactive emit a
signal; they do not replace the unattended Omni automation.

Frontend setup:

```bash
cd frontend
cp .env.example .env.local
pnpm install
pnpm dev
```

Fill in a Privy app/client ID to enable embedded-wallet login; without it the
app falls back to an injected wallet. With no contract addresses configured the
UI states that it cannot establish current state instead of showing placeholder
data.

## Evidence

The current testnet addresses and verified wiring are in
`deployments/artemis-unichain-sepolia.json` and
`deployments/reactive-omni-lasna-sepolia.json`. The active stack is the
November 28 Chainlink-backed redeployment: hook
`0x1d6EB0C54358823baDBaD71A4F6cA840F1B50040`, relay
`0xa451F452055351dE4745619414FDA08f1175C3a6`, and callback
`0xFddB2d471afC3a7DEE05A50c2D72F0Fe9b93DA92`. Epoch 1 is active.
The 24-hour freshness window is testnet-only; do not reuse it for mainnet.

`deployments/evidence.md` records a historical verified hedge attempt with its linked
transaction hashes, gas and cross-chain timing caveats; `scripts/collect-attempt.sh`
assembles the same fields for new attempts. `deployments/abis/` contains current
ABIs. Do not attribute that older evidence to the fresh deployment. Broadcast logs are committed under
`contracts/broadcast/`.

The current deployment path uses Chainlink's on-chain ETH/USD feed, so it does
not need a Pyth API key, relayer, or paid update transaction.
