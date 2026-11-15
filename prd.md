# Artemis Hook

## Project Description

Artemis is a Uniswap V4 hook that delivers near-complete impermanent loss
protection for liquidity providers through an automated dual-layer defense
system. It combines real-time delta-neutral hedging with an underwriter-backed
insurance pool to neutralize IL from two directions simultaneously. When a swap
shifts an LP's exposure, Artemis calculates the net delta, emits a cross-chain
signal via Reactive Network to adjust a hedging position on a perpetuals
exchange, and simultaneously collects a dynamic premium from swap fees into an
ERC-4626 vault. If the hedge cannot perfectly neutralize the loss—due to basis
risk, funding rate spikes, or correlation breakdowns—the insurance pool settles
claims automatically using the deterministic IL formula, requiring zero
governance votes, off-chain oracles, or subjective claim adjudication. The
result is a self-contained, production-grade yield-protection layer that
transforms volatile AMM positions into sustainable, predictable on-chain
returns.

---

# Product Requirements Document: Artemis Hook

## Hybrid Delta-Neutral & IL Insurance System for Uniswap V4

---

**Document Version:** 1.0  
**Target:** UHI9 Hookathon — Impermanent Loss & Yield Systems Track  
**Sponsor Integration:** Reactive Network (Cross-chain hedging execution)

---

## 1. Executive Summary

### 1.1 Product Vision

Artemis is a Uniswap V4 hook that provides LPs with near-complete impermanent
loss protection through a dual-layer defense system. Layer 1 is a delta-neutral
hedging engine that maintains offsetting positions across perpetuals exchanges.
Layer 2 is an underwriter-backed insurance pool that covers residual basis risk
when perfect hedging is uneconomical.

### 1.2 Problem Statement

Liquidity providers on Uniswap lose an estimated $500M+ annually to impermanent
loss. Existing solutions fall into two incomplete categories: delta-neutral
protocols (GMX GLP, Ethena) that still carry basis risk and funding rate
exposure, and insurance protocols (Nexus Mutual) that rely on subjective claims
adjudication and governance voting. Neither provides fully automated,
mathematically-guaranteed protection inside the AMM itself.

### 1.3 Solution Overview

Artemis combines both approaches into a single hook. On every swap, the hook
calculates the LP position's net delta. When delta exceeds a configurable
threshold, a Reactive Smart Contract triggers a hedging adjustment on an
external perpetuals exchange. Simultaneously, a small premium from swap fees
accumulates in an ERC-4626 underwriter vault to cover any residual IL that the
hedge doesn't perfectly neutralize. IL settlement is deterministic—using the
formula `IL = 2√r/(1+r) - 1`—requiring zero human intervention.

---

## 2. Market & Competitive Analysis

### 2.1 Existing Solutions

| Solution                | Approach                           | Gap                                                                        |
| ----------------------- | ---------------------------------- | -------------------------------------------------------------------------- |
| BELTA RFC               | IL insurance with underwriter pool | Governance RFC only; no live implementation; no delta-hedging layer        |
| HedgeLP (HackMoney '26) | Delta-neutral via GMX shorts       | Single-direction hedging; no insurance fallback; no cross-chain automation |
| Pendle / YieldBasis     | Yield-principal token split        | Doesn't address IL directly; requires buyers for yield tokens              |
| Ethena                  | Delta-neutral stablecoin           | Institutional scale; not available as hook-level LP protection             |
| Nexus Mutual            | Discretionary claims insurance     | Subjective claim voting; slow settlement; doesn't use V4 hooks             |

### 2.2 Unique Value Proposition

Artemis is the first system to layer deterministic IL insurance on top of
automated delta hedging, executed entirely within Uniswap V4's hook callbacks
with cross-chain hedging via Reactive Network. No governance votes. No off-chain
oracles for claims. No keeper-dependent settlement.

---

## 3. System Architecture

### 3.1 High-Level Overview

```text
┌─────────────────────────────────────────────────────────────┐
│                       Uniswap V4 Pool                       │
│ ┌───────────────┐  ┌──────────────┐   ┌──────────────────┐  │
│ │  beforeSwap() │  │  afterSwap() │   │afterRemoveLiq()  │  │
│ │  ┌─────────┐  │  │  ┌─────────┐ │   │  ┌────────────┐  │  │
│ │  │Dynamic  │  │  │  │Delta    │ │   │  │IL Calc &   │  │  │
│ │  │Fee Adj  │  │  │  │Check +  │ │   │  │Settlement  │  │  │
│ │  │         │  │  │  │Emit Event││   │  │            │  │  │
│ │  └─────────┘  │  │  └────┬────┘ │   │  └─────┬──────┘  │  │
│ └───────────────┘  └───────┼──────┘   └────────┼─────────┘  │
│                            │                   │            │
└─────────────────────────────┼──────────────────┼────────────┘
                              │                  │
           ┌─────────▼──────┐          ┌───────▼─────────┐
           │ Reactive Smart │          │   Underwriter   │
           │    Contract    │          │ Pool (ERC-4626) │
           │   (Reactive    │          │                 │
           │    Network)    │          │   ┌───────────┐ │
           │                │          │   │   Epoch   │ │
           │  ┌──────────┐  │          │   │ Settlement│ │
           │  │Trigger   │  │          │   └───────────┘ │
           │  │Cross-Chn │  │          │                 │
           │  │Hedge Adj │  │          │   ┌───────────┐ │
           │  └────┬─────┘  │          │   │   Aave    │ │
           └───────┼────────┘          │   │ Yield Gen │ │
                   │                   │   └───────────┘ │
           ┌───────▼────────┐          └─────────────────┘
           │ Perps Exchange │
           │  (GMX/Hyper)   │
           └────────────────┘
```

### 3.2 Smart Contract Components

#### 3.2.1 ArtemisHook.sol

The main hook contract deployed via CREATE2 with salt-mined address encoding
required permissions.

**Hook Permissions Required:**

```solidity
// Mined into contract address via CREATE2 salt
uint160 constant REQUIRED_PERMISSIONS =
    uint160(Hooks.BEFORE_SWAP_FLAG) |
    uint160(Hooks.AFTER_SWAP_FLAG) |
    uint160(Hooks.AFTER_ADD_LIQUIDITY_FLAG) |
    uint160(Hooks.AFTER_REMOVE_LIQUIDITY_FLAG);
```

**Callback Logic:**

| Callback             | Responsibilities                                                                  |
| -------------------- | --------------------------------------------------------------------------------- |
| beforeSwap           | Apply dynamic fee based on volatility; ensure premium collection                  |
| afterSwap            | Calculate new pool delta; emit hedging signal if threshold exceeded               |
| afterAddLiquidity    | Register position; snapshot entry price; validate against adverse selection rules |
| afterRemoveLiquidity | Calculate IL; trigger settlement payout from underwriter pool                     |

**Dynamic Fee Logic:**

```solidity
function _beforeSwap(address, IPoolManager.SwapParams calldata, bytes calldata)
    internal override returns (bytes4, BeforeSwapDelta, uint24)
{
    uint256 volatility = volatilityOracle.getEWMA();

    // Base fee + volatility premium
    uint24 dynamicFee = BASE_FEE + uint24(volatility * PREMIUM_MULTIPLIER / 1e18);

    // Cap at max fee
    if (dynamicFee > MAX_FEE) dynamicFee = MAX_FEE;

    // 80% to LPs, 12% to underwriters, 8% to protocol
    return (this.beforeSwap.selector, toBeforeSwapDelta(0, 0), dynamicFee);
}
```

**Delta Calculation & Hedging Signal:**

```solidity
function _afterSwap(address, IPoolManager.SwapParams calldata, BalanceDelta delta, bytes calldata)
    internal override returns (bytes4, int128)
{
    // Calculate net delta from pool reserves
    (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(poolId);
    uint256 price = FullMath.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);

    // Delta = (token1_value - token0_value) / total_value
    int256 netDelta = _calculateNetDelta(price);

    // If delta exceeds threshold, emit event for Reactive Network
    if (abs(netDelta) > DELTA_THRESHOLD) {
        emit HedgeSignal(poolId, netDelta, block.timestamp);
    }

    // Update volatility oracle
    volatilityOracle.update(price);

    return (this.afterSwap.selector, 0);
}
```

#### 3.2.2 UnderwriterPool.sol

ERC-4626 vault accepting stablecoin deposits from underwriters seeking yield.

**Key Parameters:**

- Deposit asset: USDC
- Epoch length: 7 days
- Yield sources: Premiums from swap fees + Aave lending yield
- Loss coverage ratio: 200% minimum (pool must hold 2x expected epoch payouts)

**Adverse Selection Defenses:**

```solidity
struct PositionValidation {
    uint256 minPositionSize;          // $10,000 minimum
    uint256 minHoldTime;              // 72 hours minimum
    int24 maxRangeWidth;              // Reject positions narrower than ±10%
    uint256 coverageActivationDelay;  // 1 hour after deposit
    uint256 maxCoverageRatio;         // 35% of IL covered
}
```

#### 3.2.3 ReactiveHedge.sol (Reactive Network)

Deployed on Reactive Network. Listens to HedgeSignal events from ArtemisHook on
the origin chain and triggers hedging transactions on destination chain(s).

```solidity
contract ReactiveHedge is IReactiveContract {
    // Origin chain: where Uniswap pool lives
    uint256 public originChainId;
    // Destination chain: where perps exchange lives
    uint256 public destinationChainId;

    // Mapping of pool ID to current hedge position
    mapping(bytes32 => HedgePosition) public positions;

    struct HedgePosition {
        address perpsExchange;    // GMX or Hyperliquid adapter
        int256 size;              // Current position size (+long, -short)
        uint256 lastRebalance;
    }

    function react(
        uint256 _chainId,
        address _contract,
        uint256 _topic,
        bytes calldata _data
    ) external override {
        // Decode HedgeSignal event
        (bytes32 poolId, int256 netDelta, uint256 timestamp) =
            abi.decode(_data, (bytes32, int256, uint256));

        // Calculate required hedge adjustment
        int256 adjustment = _calculateAdjustment(poolId, netDelta);

        // Submit cross-chain transaction via Reactive Network callback
        _triggerHedgeAdjustment(destinationChainId, poolId, adjustment);
    }
}
```

#### 3.2.4 EpochSettlement.sol

Manages 7-day settlement cycles for IL payouts from the underwriter pool.

```solidity
contract EpochSettlement {
    struct Epoch {
        uint256 startTime;
        uint256 endTime;
        uint256 totalPremiumsCollected;
        uint256 totalClaimsPaid;
        uint256 underwriterPoolBalance;
        bool settled;
    }

    // Keeper-triggered settlement at epoch end
    function settleEpoch(uint256 epochId) external {
        Epoch storage epoch = epochs[epochId];
        require(block.timestamp >= epoch.endTime, "Epoch not ended");
        require(!epoch.settled, "Already settled");

        // Calculate returns for underwriters
        uint256 profit = epoch.totalPremiumsCollected - epoch.totalClaimsPaid;

        if (profit > 0) {
            // Distribute profit to underwriters pro-rata
            underwriterPool.distributeYield(profit);
        } else {
            // Socialize losses across underwriters
            underwriterPool.socializeLoss(abs(profit));
        }

        epoch.settled = true;
    }
}
```

#### 3.2.5 VolatilityOracle.sol

Tracks exponentially weighted moving average of price volatility to dynamically
adjust fees and hedging thresholds.

```solidity
contract VolatilityOracle {
    uint256 public ewmaVolatility;
    uint256 public constant DECAY_FACTOR = 0.94e18; // 94% weight on historical

    function update(uint256 currentPrice) external onlyHook {
        uint256 returns = _calculateReturns(currentPrice);
        uint256 squaredReturns = (returns * returns) / 1e18;

        // EWMA = λ * historical + (1-λ) * current
        ewmaVolatility = (DECAY_FACTOR * ewmaVolatility +
                          (1e18 - DECAY_FACTOR) * squaredReturns) / 1e18;
    }
}
```

## 4. Economic Model

### 4.1 Fee Flow Architecture

```text
User Swap Fee (100%)
        │
        ▼
┌───────────────────────┐
│    Dynamic Fee        │
│    (0.05% - 1.00%)    │
│  Based on volatility  │
└───────┬───────────────┘
        │
        ├──► 80% → LP Fee Revenue (standard yield)
        │
        ├──► 12% → Underwriter Pool (insurance premium)
        │         └──► Aave lending (base yield ~5% APY)
        │         └──► IL claim payouts (35% of LP losses)
        │         └──► Underwriter profit (if premiums > claims)
        │
        └──► 8% → Protocol Treasury (Artemis revenue)
```

### 4.2 IL Settlement Formula

```solidity
function calculateIL(uint160 entryPrice, uint160 exitPrice)
    public pure returns (uint256 ilPercentage)
{
    // r = price ratio (exit/entry)
    uint256 r = (uint256(exitPrice) * 1e18) / uint256(entryPrice);

    // IL = 2√r/(1+r) - 1
    uint256 sqrtR = Math.sqrt(r * 1e18);
    uint256 numerator = 2 * sqrtR;
    uint256 denominator = (1e18 + r);
    uint256 il = (numerator * 1e18) / denominator;

    // Returns as percentage with 18 decimals (e.g., 0.05e18 = 5% IL)
    return il > 1e18 ? 0 : 1e18 - il;
}
```

### 4.3 Coverage Tiers

| Tier     | Premium (% of fees) | IL Coverage | Min Position | Min Hold |
| -------- | ------------------- | ----------- | ------------ | -------- |
| Basic    | 8%                  | 20%         | $5,000       | 48 hours |
| Standard | 12%                 | 35%         | $10,000      | 72 hours |
| Premium  | 18%                 | 50%         | $25,000      | 7 days   |

### 4.4 Backtest Projections

Based on BELTA's 5.1-year backtest methodology applied to the combined system:

| Scenario                     | Unhedged LP | Delta-Hedge Only | Artemis (Combined) |
| ---------------------------- | ----------- | ---------------- | ------------------ |
| Bull market (+150% ETH)      | +12.4%      | +8.1%            | +10.3%             |
| Bear market (-70% ETH)       | -34.5%      | -1.5%            | -0.8%              |
| Sideways (±10% ETH)          | +18.2%      | +15.7%           | +16.1%             |
| COVID crash (-45% in 7 days) | -28.3%      | -2.8%            | -1.1%              |
| 5-year average               | +4.0%/yr    | +6.8%/yr         | +7.2%/yr           |

## 5. Technical Implementation Plan

### 5.1 Development Phases

**Phase 1: Core Hook & Insurance Layer (Days 1-2)**

| Task                       | Deliverable                               | Tech Stack                     |
| -------------------------- | ----------------------------------------- | ------------------------------ |
| CREATE2 salt-mining script | Deploy address with valid permission bits | Foundry, Solidity              |
| ArtemisHook skeleton       | All 4 callback implementations            | Solidity 0.8.25+, OpenZeppelin |
| VolatilityOracle           | EWMA tracker with update mechanism        | Solidity                       |
| UnderwriterPool            | ERC-4626 vault with deposit/withdraw      | Solidity, OpenZeppelin         |
| IL Calculator              | Deterministic IL settlement function      | Solidity, PRBMath              |

_Checkpoint: Hook deployed to testnet with insurance functionality_

**Phase 2: Delta Hedging & Cross-Chain (Days 3-4)**

| Task                        | Deliverable                         | Tech Stack                 |
| --------------------------- | ----------------------------------- | -------------------------- |
| Delta calculation module    | Net delta from sqrtPriceX96         | Solidity, TickMath         |
| HedgeSignal event emission  | Events on afterSwap with delta data | Solidity                   |
| ReactiveHedge contract      | RSC listening on Reactive Network   | Solidity, Reactive SDK     |
| GMX adapter                 | Open/close perp position interface  | Solidity, GMX V2 contracts |
| Cross-chain hedge execution | End-to-end hedge adjustment flow    | Reactive Network           |

_Checkpoint: Working hedging loop: swap → event → RSC → GMX position_

**Phase 3: Integration & Testing (Days 5-6)**

| Task                | Deliverable                                         | Tech Stack                 |
| ------------------- | --------------------------------------------------- | -------------------------- |
| EpochSettlement     | 7-day cycle with keeper simulation                  | Solidity                   |
| Multi-pool support  | Single underwriter vault across pools               | Solidity                   |
| Integration tests   | Full E2E: deposit → swap → hedge → withdraw → claim | Foundry                    |
| Backtest simulation | Monte Carlo with historical ETH data                | Python, Foundry fork tests |
| Frontend            | LP dashboard showing IL protection status           | Next.js, wagmi, viem       |

_Checkpoint: Demo-ready product_

### 5.2 Testing Strategy

```solidity
// Key test scenarios
contract ArtemisTest is Test {
    // Test 1: LP deposits, price crashes 50%, withdraws — verify 35% IL covered
    function testILCoverage() public { }

    // Test 2: Delta exceeds threshold — verify Reactive Network event emitted
    function testHedgeSignal() public { }

    // Test 3: Underwriter pool has insufficient funds — verify loss socialization
    function testUnderwriterLossSocialization() public { }

    // Test 4: Position below minimum size rejected
    function testAdverseSelectionRejected() public { }

    // Test 5: Narrow range position rejected
    function testNarrowRangeRejected() public { }

    // Test 6: Epoch settles correctly with profit distribution
    function testEpochSettlement() public { }

    // Test 7: Dynamic fee increases during high volatility
    function testDynamicFee() public { }

    // Test 8: Bidirectional hedge opens correctly based on net delta
    function testBidirectionalHedge() public { }
}
```

## 6. Risk Analysis & Mitigation

### 6.1 Protocol Risks

| Risk                        | Severity | Mitigation                                                                    |
| --------------------------- | -------- | ----------------------------------------------------------------------------- |
| Smart contract exploit      | Critical | Audited OpenZeppelin libraries; no upgradeability; minimal external calls     |
| Oracle manipulation         | High     | Use Pyth pull oracle with confidence intervals for hedging decisions          |
| Funding rate inversion      | Medium   | Hedge across multiple venues; automatic rotation to cheapest funding          |
| Underwriter bank run        | Medium   | Epoch-based withdrawals with 7-day notice period                              |
| Adverse selection by LPs    | High     | Position validation rules; coverage activation delay; narrow-range rejection  |
| Cross-chain message failure | Medium   | Reactive Network guarantees delivery; timeout fallback to insurance-only mode |
| Basis risk on perps         | Medium   | Layer 2 insurance covers residual; dynamic hedge ratio based on correlation   |

### 6.2 Economic Risks

| Risk                  | Scenario                                         | Mitigation                                                                         |
| --------------------- | ------------------------------------------------ | ---------------------------------------------------------------------------------- |
| Premium insufficient  | Claims exceed premiums for 3+ consecutive epochs | Dynamic premium adjustment; reduce coverage ratio                                  |
| Correlation breakdown | stETH depegs, hedge ineffective                  | Multi-asset hedging basket; pause new LP deposits during depeg                     |
| Black swan event      | >50% single-day crash                            | Circuit breaker: pause IL claims above catastrophic threshold; socialize via epoch |

## 7. Go-to-Market Strategy (Post-Hackathon)

### 7.1 Revenue Model

| Revenue Stream           | Mechanism                                   | Projected Share |
| ------------------------ | ------------------------------------------- | --------------- |
| Protocol fee             | 8% of dynamic swap fees                     | 60%             |
| Withdrawal fee           | 0.1% on early underwriter withdrawals       | 15%             |
| Premium tier upgrade fee | One-time fee to move between coverage tiers | 10%             |
| Custom pool deployment   | White-label hook for DAOs/protocols         | 15%             |

### 7.2 Target Pools (Launch)

| Pool       | TVL   | Rationale                                               |
| ---------- | ----- | ------------------------------------------------------- |
| ETH/USDC   | $50M+ | Highest volume; most IL pain; perps liquidity available |
| WBTC/USDC  | $20M+ | Correlated with ETH; diversifies underwriter risk       |
| wstETH/ETH | $10M+ | Low IL but high volume; ideal for fee generation        |

### 7.3 Competitive Moats

- Hook-level integration — Impossible to replicate without V4 hook architecture
- Dual-layer protection — Delta hedging + insurance creates redundancy
  competitors can't match
- Deterministic settlement — No governance, no oracles, no disputes
- Reactive Network partnership — First-mover on cross-chain automated hedging
- Underwriter liquidity — Capital providers locked into epochs create sticky TVL

## 8. Deliverables Checklist

Required for Hookathon Submission

| Deliverable                          | Format                | Priority |
| ------------------------------------ | --------------------- | -------- |
| ArtemisHook.sol                      | Production Solidity   | P0       |
| UnderwriterPool.sol (ERC-4626)       | Production Solidity   | P0       |
| ReactiveHedge.sol (Reactive Network) | Production Solidity   | P0       |
| EpochSettlement.sol                  | Production Solidity   | P1       |
| VolatilityOracle.sol                 | Production Solidity   | P1       |
| CREATE2 deployment script            | Foundry script        | P0       |
| Unit tests (≥85% coverage)           | Foundry test suite    | P0       |
| Integration tests (E2E flow)         | Foundry test suite    | P0       |
| Backtest results                     | Python notebook / CSV | P1       |
| Demo frontend                        | Next.js deployment    | P1       |
| 2-minute pitch video                 | Video                 | P0       |
| Architecture diagram                 | PNG/SVG               | P0       |
| README with setup instructions       | Markdown              | P0       |

## 9. Open Questions & Assumptions

| Question                                 | Assumption                                         | Needs Validation             |
| ---------------------------------------- | -------------------------------------------------- | ---------------------------- |
| Which chain for initial deployment?      | Arbitrum (GMX liquidity, Reactive Network support) | Confirm testnet availability |
| Reactive Network callback latency?       | <30 seconds for cross-chain message delivery       | Test in development          |
| Optimal DELTA_THRESHOLD?                 | 5% deviation from neutral                          | Backtest for tuning          |
| Underwriter APY target?                  | 8-12% net of claims                                | Validate with backtest data  |
| Max coverage ratio sustainable?          | 35% of IL                                          | BELTA backtest supports this |
| Gas cost of afterSwap delta calculation? | <50k gas incremental                               | Profile in tests             |
