// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Lifecycle of a single managed strategy epoch.
/// @dev Activation failure moves Enrolling -> Activating -> Cancelling -> Refunded.
enum EpochState {
    Enrolling,
    Activating,
    Active,
    Closing,
    Settled,
    Cancelling,
    Refunded
}

/// @notice Reconciliation state of a hedge execution request.
enum OrderStatus {
    None,
    Pending,
    Confirmed,
    Rejected,
    Expired
}

/// @notice An absolute-target hedge instruction. Exposures are signed WAD amounts:
/// negative means short ETH. A target is never summed with other targets - it is
/// reconciled against the venue's actual confirmed position.
struct HedgeOrder {
    uint64 requestId;
    uint64 epochId;
    int256 targetExposureWad;
    uint256 collateralDelta;
    uint256 minPriceWad;
    uint256 maxPriceWad;
    uint64 createdAt;
    uint64 expiry;
    OrderStatus status;
}

/// @notice Immutable-per-epoch accounting snapshot. Proceeds are stored as a total
/// and redeemed pull-style so settlement never iterates over participants.
struct Epoch {
    uint64 id;
    uint256 totalPrincipal;
    uint256 totalShares;
    uint256 lpAllocation;
    uint256 marginAllocation;
    uint256 distributable;
    uint256 redeemed;
    uint64 startedAt;
    uint64 duration;
    uint256 entryPriceWad;
    bytes32 termsHash;
    bool finalized;
}

/// @notice Description of the single concentrated LP position the strategy manages.
struct ManagedPosition {
    bytes32 poolId;
    int24 tickLower;
    int24 tickUpper;
    uint128 liquidity;
    bool token0IsEth;
    uint8 token0Decimals;
    uint8 token1Decimals;
}
