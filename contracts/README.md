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
| `src/libraries/ExposureMath.sol` | Signed WAD LP exposure with token order and decimal handling |
| `src/types/ArtemisTypes.sol` | Epoch, order and managed-position types |
| `src/interfaces/` | Narrow venue, collateral, hook and price-view interfaces |
| `src/mocks/` | **Labelled local test doubles only** - not live venue/automation evidence |
| `test/` | Unit + fuzz tests for each component |

## Commands

```shell
forge build
forge fmt --check
forge test
forge lint
```

## Integration status

The adapter is written against `IHedgeVenue`; it still needs to be pointed at the
real UniPerp adapter with confirmed market identifiers and position semantics.
`ArtemisReactive`, `UnderwriterVault`, `EpochSettlement` and `PriceGuard` are not
implemented yet - see the implementation plan. Do not present `MockHedgeVenue`
tests as live hedge evidence.
