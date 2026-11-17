# Artemis contracts

Foundry project for the Artemis managed-LP + hedged-coverage strategy. Pinned to
Solidity `0.8.26` to match the vendored v4-core. See `../implementation-plan.md`
for milestones and `../DEPENDENCIES.md` for pins and provenance.

## Layout

| Path | Responsibility |
| --- | --- |
| `src/ArtemisVault.sol` | Batch LP enrollment, epoch state machine, share accounting, pull redemption |
| `src/ArtemisHook.sol` | Signal-only v4 hook: range-aware ETH target, drift band, cooldown, unwind |
| `src/UniPerpHedgeAdapter.sol` | Coll custody, short execution, requested/pending/confirmed exposure, reconciliation |
| `src/UniPerpVenue.sol` | Real IHedgeVenue implementation for UniPerp (ERC-721 positions, router/margin mapping) |
| `src/UnderwriterVault.sol` | ERC-4626 USDC vault, reserved maximums, frozen withdrawals, pending/earned premiums |
| `src/EpochSettlement.sol` | Resumable close, HODL-relative shortfall, capped payout, one settlement observation |
| `src/libraries/ExposureMath.sol` | Signed WAD LP exposure with token order and decimal handling |
| `src/types/ArtemisTypes.sol` | Epoch, order and managed-position types |
| `src/interfaces/` | Narrow venue, collateral, hook and price-view interfaces |
| `src/mocks/` | **Labelled local test doubles only** - not live venue/automation evidence |
| `test/` | Unit + fuzz tests for each component |
| `src-reactive/ArtemisReactive.sol` | Lasna signal relay, guards, callback requests (Solc 0.8.29) |
| `src-reactive/ArtemisCallback.sol` | Destination dispatcher with proxy + reactive-sender auth (Solc 0.8.29) |
| `test-reactive/` | Omni relay tests with labelled system/proxy doubles |

## Commands

```shell
forge build
forge fmt --check
forge test
forge lint
FOUNDRY_PROFILE=reactive forge test
```

The two profiles use different Solc versions (0.8.26 for v4, 0.8.29 for
reactive-lib-omni); see `../DEPENDENCIES.md`.

## Integration status

The adapter now has a real `UniPerpVenue` implementation. The full short
lifecycle has been verified on a **fork** of Unichain Sepolia; see
`test/UniPerpFeasibility.fork.t.sol`. Fork verification is not live venue evidence.
`ArtemisReactive`, `UnderwriterVault`, `EpochSettlement` and `PriceGuard` are not
implemented yet - see the implementation plan. Do not present `MockHedgeVenue`
tests as live hedge evidence.
