# Future implementation plan

Open items carried out of the testnet submission. Each lists the problem, why it
was deferred, and the work needed. Evidence for the current state is in
`.decision-log.md` and `predeployment-test-matrix.md`.

## 1. Align the live hook with the repository

**Problem.** The deployed `ArtemisHook` (`0x1d6EB0C54358823baDBaD71A4F6cA840F1B50040`)
was built from commit `486a499`. HEAD additionally enforces
`requestId == nextRequestId - 1` in `acknowledge()` and declares `error WrongSignal`.
The live creation code equals HEAD minus those two lines byte-for-byte and is
Sourcify-verified against that older source. Hook tests that exercise
`WrongSignal` therefore cover behaviour the live contract lacks.

**Why deferred.** The hook is referenced by the vault (immutable), settlement,
adapter and callback, and the venue's `controller` can only be set once. A hook
redeploy cascades into a full stack redeploy, and would strand live epoch-2
capital unless the epoch is closed first.

**Work.**
1. Close epoch 2 with the no-redeploy path (`emergencyCloseAll` → `reconcile` →
   `beginClose` → … → `finalize`), redeem, and confirm the vault is `Settled`.
2. Re-mine the hook salt (`script-artemis/MineArtemisHook.s.sol`) and run
   `DeployArtemis.s.sol` with the owned UniPerp addresses; deploy a fresh venue
   (its controller is one-shot).
3. Redeploy callback and reactive against the new addresses; set
   `reactive.setCurrentEpoch` **before** activating.
4. Update `deployments/`, run `scripts/export-abis.sh`, `scripts/verify-sources.sh all`
   (the hook line then verifies against HEAD), `scripts/check-artifact-consistency.sh`,
   and `frontend/.env.example`.

## 2. Close FLOW-01 with a swap-driven signal

**Problem.** The correlated Active-epoch chain was recorded live
(`HedgeTargetSet` → `ExposureRequested`/`HedgeDispatched` → `ExposureConfirmed` →
`RequestAcknowledged`/`HedgeSettled`), but its signals came from the cron
`retryLatestTarget` path. The smoke-test swap hit the `requestOutstanding` latch
and only updated `latestDesiredTarget`. With the cron-retry guard in place a
converged hedge no longer re-signals, so a clean swap-driven run must be
produced deliberately.

**Work.** On an idle hook (`requestOutstanding = false`, no pending adapter
request, reactive epoch already set), perform a swap large enough to exceed the
drift band after the cooldown, then capture the correlated receipts
(`scripts/collect-attempt.sh`) and record them in `deployments/evidence.md`.
Mark the attempt as live, not fork.

## 3. Automate reactive funding and cron cost

**Problem.** The reactive contract must hold lREACT and `coverDebt()` must be
called after top-ups; `react()` is blocked while debt exceeds balance. The cron
costs about 0.0136 lREACT per tick, so an unattended deployment runs dry in hours.
This happened live and left the hook latched.

**Work.** Add a funding/health monitor (balance, `sys.debt`, `proxy.debt`,
latch state) alerting well before exhaustion; decide whether the cron should
auto-disable when no epoch is `Active` or the hedge has converged; document the
funding budget per epoch duration.

## 4. Insolvency recovery

**Problem.** Insolvency freezes exits and claims and records the state, but a
pro-rata recovery snapshot is not implemented.

**Work.** Specify the recovery accounting (per-share entitlement under a
shortfall), implement and invariant-test it, and add fork/unit cases for partial
and total shortfall.

## 5. Mainnet readiness (out of scope for the testnet submission)

- Replace the 24-hour Chainlink freshness window (`MAX_EXECUTION_PRICE_AGE`,
  testnet-only) with a separately reviewed tight bound.
- Scenario-test the economic defaults (65% hedge ratio, 35% coverage, 5% max
  payout, 25 bp premium, 200 bp band / 60 s cooldown) before real capital.
- Independent security review of the hook, adapter, settlement and callback
  authentication paths.
