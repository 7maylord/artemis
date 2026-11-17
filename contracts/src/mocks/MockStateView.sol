// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IExposureStateView} from "../interfaces/IArtemisInterfaces.sol";

/// @notice LABELLED LOCAL TEST DOUBLE for the pool price view.
contract MockStateView is IExposureStateView {
    uint160 public priceX96;
    int24 public tick;

    function setSlot0(uint160 _priceX96, int24 _tick) external {
        priceX96 = _priceX96;
        tick = _tick;
    }

    function getSlot0(PoolId) external view override returns (uint160, int24, uint24, uint24) {
        return (priceX96, tick, 0, 0);
    }
}
