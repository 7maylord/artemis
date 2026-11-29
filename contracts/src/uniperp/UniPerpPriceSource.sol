// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IPriceSource} from "../EpochSettlement.sol";

interface IFundingOracleLite {
    function getMarkPrice(PoolId poolId) external view returns (uint256);
}

interface IChainlinkFeed {
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

/// @notice Adapts the live UniPerp mark price to Artemis settlement's price
/// interface. Returns the configured Chainlink feed's update time; callers
/// enforce freshness rather than treating a local read timestamp as fresh data.
contract UniPerpPriceSource is IPriceSource {
    IFundingOracleLite public immutable oracle;
    PoolId public immutable poolId;
    IChainlinkFeed public immutable feed;

    constructor(address oracle_, bytes32 poolId_, address feed_) {
        oracle = IFundingOracleLite(oracle_);
        poolId = PoolId.wrap(poolId_);
        feed = IChainlinkFeed(feed_);
    }

    function latestPriceWad() external view returns (uint256 priceWad, uint64 observedAt) {
        (,,, uint256 updatedAt,) = feed.latestRoundData();
        if (updatedAt == 0 || updatedAt > type(uint64).max) revert();
        return (oracle.getMarkPrice(poolId), uint64(updatedAt));
    }
}
