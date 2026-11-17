// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ICollateralAdapter, IArtemisHook} from "../interfaces/IArtemisInterfaces.sol";
import {ManagedPosition} from "../types/ArtemisTypes.sol";

/// @notice LABELLED LOCAL TEST DOUBLE for margin custody.
contract MockCollateralAdapter is ICollateralAdapter {
    IERC20 public immutable asset;
    uint256 public deposited;

    constructor(address _asset) {
        asset = IERC20(_asset);
    }

    function depositCollateral(uint256 amount) external override {
        deposited += amount;
        require(asset.transferFrom(msg.sender, address(this), amount), "transfer");
    }

    function withdrawCollateral(uint256 amount) external override {
        deposited -= amount;
        require(asset.transfer(msg.sender, amount), "transfer");
    }
}

/// @notice LABELLED LOCAL TEST DOUBLE for the signal hook.
contract MockArtemisHook is IArtemisHook {
    bool public armed;
    uint64 public epochId;
    uint256 public hedgeRatioBps;
    uint256 public disarms;
    ManagedPosition public position;

    function armEpoch(uint64 _epochId, ManagedPosition calldata _position, uint256 _hedgeRatioBps) external override {
        armed = true;
        epochId = _epochId;
        position = _position;
        hedgeRatioBps = _hedgeRatioBps;
    }

    function disarm() external override {
        armed = false;
        ++disarms;
    }

    function setAcknowledger(address) external override {}
}
