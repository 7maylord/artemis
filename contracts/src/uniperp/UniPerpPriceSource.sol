// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IPriceSource} from "../EpochSettlement.sol";

interface IFundingOracleLite {
    function getMarkPrice(PoolId poolId) external view returns (uint256);
    function getMarketPythPrice(PoolId poolId) external view returns (uint256 price, uint256 publishTime);
}

/// @notice Adapts the live UniPerp mark price to Artemis settlement's price
/// interface. It requires the venue's configured Pyth market feed to be fresh
/// and returns its publish time; a local read timestamp is not treated as oracle
/// freshness.
contract UniPerpPriceSource is IPriceSource {
    IFundingOracleLite public immutable oracle;
    PoolId public immutable poolId;

    constructor(address oracle_, bytes32 poolId_) {
        oracle = IFundingOracleLite(oracle_);
        poolId = PoolId.wrap(poolId_);
    }

    function latestPriceWad() external view returns (uint256 priceWad, uint64 observedAt) {
        (, uint256 publishTime) = oracle.getMarketPythPrice(poolId);
        if (publishTime == 0 || publishTime > type(uint64).max) revert();
        return (oracle.getMarkPrice(poolId), uint64(publishTime));
    }
}
