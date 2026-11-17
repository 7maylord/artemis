// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title IHedgeVenue
/// @notice Minimal surface the Artemis adapter needs from a perps venue.
/// @dev UniPerp-specific position IDs, market identifiers and margin semantics are
/// adapted here. Sizes are WAD-denominated ETH notionals; prices are WAD USDC/ETH.
/// The adapter never infers fills from a submitted order - it always reads the
/// venue's actual position state before confirming exposure.
interface IHedgeVenue {
    function depositCollateral(address asset, uint256 amount) external;

    function withdrawCollateral(address asset, uint256 amount) external;

    function collateralBalance(address account, address asset) external view returns (uint256);

    /// @notice Collateral not currently locked in an open position.
    function freeCollateral(address account, address asset) external view returns (uint256);

    function openShort(uint256 marketId, uint256 collateral, uint256 sizeWad, uint256 minPriceWad)
        external
        returns (uint256 positionId);

    function increaseShort(uint256 positionId, uint256 collateralDelta, uint256 sizeDeltaWad, uint256 minPriceWad)
        external;

    function decreaseShort(uint256 positionId, uint256 collateralDelta, uint256 sizeDeltaWad, uint256 maxPriceWad)
        external;

    function closeShort(uint256 positionId, uint256 maxPriceWad) external;

    function positionExists(uint256 positionId) external view returns (bool);

    function positionSizeWad(uint256 positionId) external view returns (uint256);

    function positionCollateral(uint256 positionId) external view returns (uint256);

    /// @notice Collateral / notional, WAD. `type(uint256).max` when size is zero.
    function marginRatioWad(uint256 positionId) external view returns (uint256);

    function ownedPositionCount(address account) external view returns (uint256);

    function ownedPositionIdAt(address account, uint256 index) external view returns (uint256);
}
