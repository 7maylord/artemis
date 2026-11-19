// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IPriceSource} from "../EpochSettlement.sol";

interface IFundingOracleLite {
    function getMarkPrice(PoolId poolId) external view returns (uint256);
}

/// @notice Adapts the live UniPerp mark price to Artemis settlement's price
/// interface. The observation timestamp is the block time of the read; the
/// underlying venue uses an already-published Pyth price.
contract UniPerpPriceSource is IPriceSource {
    IFundingOracleLite public immutable oracle;
    PoolId public immutable poolId;

    constructor(address oracle_, bytes32 poolId_) {
        oracle = IFundingOracleLite(oracle_);
        poolId = PoolId.wrap(poolId_);
    }

    function latestPriceWad() external view returns (uint256 priceWad, uint64 observedAt) {
        return (oracle.getMarkPrice(poolId), uint64(block.timestamp));
    }
}
