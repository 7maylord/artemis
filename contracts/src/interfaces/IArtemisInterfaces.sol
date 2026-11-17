// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ManagedPosition} from "../types/ArtemisTypes.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

/// @notice Narrow view of StateView used by the hedge signal hook.
interface IExposureStateView {
    function getSlot0(PoolId poolId)
        external
        view
        returns (uint160 sqrtPriceX96, int24 tick, uint24 protocolFee, uint24 lpFee);
}

/// @notice Minimal view of the adapter used by the vault for margin custody.
interface ICollateralAdapter {
    function depositCollateral(uint256 amount) external;

    function withdrawCollateral(uint256 amount) external;
}

/// @notice Minimal view of the hook used by the vault to arm/disarm signals.
interface IArtemisHook {
    function armEpoch(uint64 epochId, ManagedPosition calldata position, uint256 hedgeRatioBps) external;

    function disarm() external;

    function setAcknowledger(address acknowledger_) external;
}
