# Artemis dependencies and provenance

Updated November 16, 2026. This file records what the contracts actually pin and
what was written for Artemis. It is a living document: update it whenever a new
upstream source is adopted.

## Pinned revisions

| Component | Source | Pinned revision | License | Used for |
| --- | --- | --- | --- | --- |
| forge-std | `foundry-rs/forge-std` | `v1.17.0` / `f3dae6e6ee381f25eb6a246f7da9b85c91a68219` (see `contracts/foundry.lock`) | MIT/Apache-2.0 | Test harness only |
| v4-hooks-public | `Uniswap/v4-hooks-public` | `e354058156f8f4f1aff1594a932513e7064956c7` (git submodule) | MIT/GPL-3.0 (per upstream) | `BaseHook`, `HookMiner` (imports only) |
| v4-core | nested in v4-hooks-public | `d153b048868a60c2403a3ef5b2301bb247884d46` | MIT | `PoolManager`, `IHooks`, `FullMath`, `TickMath`, `FixedPoint96`, reference `LiquidityAmounts` in tests |
| v4-periphery | nested in v4-hooks-public | `07336f2144f522874e2c3c85e04d1d3f8d5fa471` | MIT | State view interfaces, `LiquidityAmounts` reference math |
| OpenZeppelin Contracts | nested in v4-hooks-public | `45f032d1bcf1a88b7bc90154d7eef76c87bf9d45` | MIT | `IERC20`, `SafeERC20`, `IERC20Metadata` |
| Solidity compiler | SVM | `0.8.26` (pinned in `contracts/foundry.toml`) | n/a | Matches pinned v4-core (`pragma solidity 0.8.26`) |

Remappings live in `contracts/remappings.txt`. `forge build` must be reproducible
from these pins; do not upgrade a library without updating this table and the
implementation plan's dependency-pinning deliverable.

## Code written for Artemis (original)

These files are new work for this event, not copies of Lambda or v4-hooks code:

- `contracts/src/types/ArtemisTypes.sol` — epoch/order/position types.
- `contracts/src/libraries/ExposureMath.sol` — original range-aware WAD exposure
  formulas. The amount math follows the canonical Uniswap v3/v4 formula; the
  token-order, decimal-normalization and signed-exposure wrappers are Artemis code.
  `test/ExposureMath.t.sol` checks it against the independently vendored
  `LiquidityAmounts` reference implementation.
- `contracts/src/UniPerpHedgeAdapter.sol` — original adapter with separated
  requested/pending/confirmed exposure, deadlines, slippage bounds, margin
  checks, expiry and venue-state reconciliation.
- `contracts/src/ArtemisVault.sol` — original batch epoch vault with pro-rata,
  pull-based redemption and nontransferable internal receipts.
- `contracts/src/ArtemisHook.sol` — original signal-only hook (drift band,
  cooldown, outstanding-request latch, zero-target unwind).
- `contracts/src/interfaces/*`, `contracts/src/mocks/*`, `contracts/test/*` —
  original interfaces, labelled local doubles and tests.

Upstream code is imported through remappings; no upstream file was copied into
`contracts/src/`.

## Referred-to but not yet integrated

- **Lambda** (`Hijanhv/lambda-protocol`): referenced in the plan as a pinned,
  attributed reference/dependency. No Lambda source has been vendored or copied
  yet. When math, vault structure, event schemas or tests are adopted, record the
  exact upstream revision, applicable license notice, reused file paths and every
  Artemis-specific modification in this file.
- **UniPerp** (`uniiPERP/uniperp`): not yet integrated. `IHedgeVenue` is an
  Artemis-authored abstraction, not UniPerp code. Real market identifiers,
  position ID semantics, collateral asset and margin model must be confirmed and
  recorded here before the adapter is pointed at a live venue.
- **Reactive Omni**: `ArtemisReactive` is not implemented. The current API,
  callback proxy addresses, subscription model and Lasna contract addresses must
  be resolved from official docs at deployment; do not reuse Lambda's historical
  addresses or ReactVM identifiers.

## Labelled test doubles (never live evidence)

`MockHedgeVenue`, `MockCollateralAdapter`, `MockArtemisHook` and `MockStateView`
are deterministic local doubles under `contracts/src/mocks/`. They exist to test
adapter and vault logic where an external venue/automation dependency is not yet
available. They are not UniPerp, Reactive or a real price feed, and must be
excluded from any live-flow demonstration or performance claim.
