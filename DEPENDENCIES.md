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
| reactive-lib-omni | `Reactive-Network/reactive-lib-omni` | `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` (git submodule) | UNLICENSED (per upstream) | `AbstractReactive`, `AbstractCallback`, `ISystemContract`, `IReactive`, `IPayable` |
| UniPerp | `uniiPERP/uniperp` | `4bfe71be558bfc7e206ebd971766554e344255a3` (git submodule) | MIT, Copyright (c) 2023 saucepoint | Venue contracts deployed by `script/DeployOwnUniPerp.s.sol` |

### Two compiler profiles (deliberate, not an accident)

v4-core pins `pragma solidity 0.8.26`; reactive-lib-omni requires `^0.8.29`.
They cannot share one compilation. `contracts/foundry.toml` therefore has:

- default profile: Solidity `0.8.26`, `src`/`test`/`out` — all v4 Artemis contracts.
- `[profile.reactive]`: Solidity `0.8.29`, `src-reactive`/`test-reactive`/`out-reactive`
  — only `ArtemisReactive` and `ArtemisCallback` plus their narrow interfaces.

Run both: `forge test` and `FOUNDRY_PROFILE=reactive forge test`. The two sides
communicate through plain ABI interfaces (`IOmniDependencies.sol`), so no v4
source is pulled into the 0.8.29 build.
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
- `contracts/src/uniperp/OpenMockUSDC.sol` and `OpenMockVETH.sol` — thin
  Artemis modifications of upstream mocks: permissionless `mint` for test
  funding. Upstream MIT notice retained in each file.
- `contracts/script/DeployOwnUniPerp.s.sol` — Artemis deployment + market setup
  script using upstream venue logic with the open mints.
- `contracts/src/UnderwriterVault.sol` and `contracts/src/EpochSettlement.sol` —
  original reserved-coverage and settlement code. ERC-4626 accounting comes from
  the pinned OpenZeppelin dependency; the policy/reservation/freeze and close
  state machine are Artemis code. Insolvency handling currently freezes exits
  and claims rather than completing a pro-rata recovery snapshot (known gap).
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
- **UniPerp** (`uniiPERP/uniperp`, inspected at `4bfe71b`): a fork feasibility
  check passed on a live Unichain Sepolia fork
  (`test/UniPerpFeasibility.fork.t.sol`, run with
  `RUN_UNIPERP_FORK_TEST=true UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org forge test --match-contract UniPerpFeasibilityForkTest -vv`;
  skipped by default so the normal suite needs no RPC).
  It opened a short, updated funding, increased exposure with a second position,
  partially closed, and fully flattened with collateral returned. The same
  lifecycle later passed through **our** `UniPerpHedgeAdapter` and the new real
  `UniPerpVenue` implementation (`contracts/src/UniPerpVenue.sol`), including
  exact return of deposited collateral. This is a fork simulation, NOT live
  evidence. The integration required these adaptations:
  - Positions are ERC-721 `uint256` token IDs, not `uint64`; `UniPerpVenue`
    implements `IERC721Receiver` and `IHedgeVenue` now uses `uint256` IDs.
  - `PerpsRouter.openPosition` takes USDC margin (6 decimals) + WAD leverage and
    derives `sizeBase`; it does not accept an absolute ETH size. Exact target
    sizing must be derived from `FundingOracle.getMarkPrice(poolId)`.
  - Increase exposure = open another position; partial decrease =
    `PerpsRouter.closePosition(sizeBps)` with a non-zero remainder; full flatten
    must use `PositionManager.closePosition(tokenId, markPrice)` because the
    router's 100% close leaves the NFT size unchanged
    (`PositionFactory.updatePosition` returns false for `newSizeBase == 0`).
  - `PositionManager.closePosition` unlocks ALL of the account's locked margin,
    so one venue account must hold at most one epoch's positions. Consequently
    `UniPerpHedgeAdapter._decreaseShort` plans all reductions first and executes
    any partial reduction before full closes.
  - `getUserPositions` still contains burned token IDs after a close (UniPerp
    removes them from the PositionManager's list, not the owner's). `UniPerpVenue`
    filters by live position size when reporting owned positions and when
    checking that it is safe to withdraw collateral.
  - `FundingOracle.getMarkPrice` reads the already-published Pyth price and
    `updateFunding(poolId)` is permissionless: no operator-only keeper or paid
    payload is required for the tested path.
  - `IHedgeVenue` and `UniPerpVenue` are Artemis-authored; no UniPerp source was
    copied into `src/`. The venue address set is recorded in
    `deployments/uniperp-unichain-sepolia.json`.

  **Address conflict resolved:** the README lists a different deployment
  (router `0x48f20d...`). Both address sets have code, but a fork short on the
  README set reverts with `InsufficientFreeBalance`: its router locks margin
  twice (once itself, once in PositionManager).

  **Artemis-owned venue (current target):** deployed to Unichain Sepolia with
  `contracts/script/DeployOwnUniPerp.s.sol` (first block `68269277`). Addresses,
  hook salt/flags and verification are in
  `deployments/uniperp-artemis-owned-unichain-sepolia.json`. The deploy script
  follows upstream logic but substitutes two Artemis-modified tokens:
  `OpenMockUSDC`/`OpenMockVETH` expose `mint(address,uint256)` with **no access
  control**, so anyone can fund test accounts. One post-deploy transaction
  authorizes `PositionFactory` on `MarginAccount` (upstream's script omits it).
  This is a self-deployed testnet venue with mock assets — label it accordingly;
  it is not the canonical UniPerp deployment.
- **Reactive Omni**: `ArtemisReactive` and `ArtemisCallback` are implemented
  against the pinned current library and tested with labelled local doubles for
  the system contract and callback proxy. They are not deployed. Resolve the
  current callback proxy address from official docs before deployment; do not
  reuse Lambda's historical addresses or ReactVM identifiers. Deployment order:
  reactive first, callback second (its `_CALLBACK_SENDER` is immutable), then
  `setCallbackRecipient` on the reactive contract.

## Labelled test doubles (never live evidence)

`MockHedgeVenue`, `MockCollateralAdapter`, `MockArtemisHook` and `MockStateView`
are deterministic local doubles under `contracts/src/mocks/`. They exist to test
adapter and vault logic where an external venue/automation dependency is not yet
available. They are not UniPerp, Reactive or a real price feed, and must be
excluded from any live-flow demonstration or performance claim.

## Artemis testnet deployment

Artemis contracts were deployed to Unichain Sepolia on 2026-11-20 at block
`68280147` against the Artemis-owned UniPerp venue. Addresses, wiring checks and
the first transaction hash are in `deployments/artemis-unichain-sepolia.json`.
This is a testnet deployment using mock, permissionless-mint assets — label
evidence accordingly. The active deployment is at block `68287235`; the earlier
block `68280147` deployment is abandoned because its adapter could not be wired
to the Omni callback.

Reactive Omni was subsequently deployed and wired: `ArtemisReactive` on Lasna
(block `8775555`) subscribes to hook/adapter events and Cron100, and
`ArtemisCallback` on Unichain Sepolia (block `68287395`) is authenticated by the
official callback proxy for chain 1301. See
`deployments/reactive-omni-lasna-sepolia.json`. Authentication and funding are
live; the full swap → react → callback → confirmed-exposure chain has not yet
been exercised end-to-end because no managed pool/epoch has been armed.
