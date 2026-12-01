// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {HedgeOrder} from "../../src/types/ArtemisTypes.sol";

/// @notice Narrow destination-side surface of the Artemis hedge adapter.
/// @dev Declared here so the Omni contracts compile independently of the v4
/// contracts (which are pinned to Solidity 0.8.26).
interface IHedgeRequestSink {
    function pendingRequestId() external view returns (uint64);
    function getOrder(uint64 requestId) external view returns (HedgeOrder memory);

    function requestExposure(
        uint64 epochId,
        int256 targetWad,
        uint256 collateralDelta,
        uint256 ethPriceWad,
        uint256 maxSlippageBps,
        uint64 expiry
    ) external returns (uint64);

    function fulfill(uint64 requestId) external;

    function expire(uint64 requestId) external;

    function reconcile() external;

    function confirmedExposureWad() external view returns (int256);
}

/// @notice Narrow view used by scheduled checks.
interface IEpochDeadline {
    function currentEpochId() external view returns (uint64);

    function epochCloseDue() external view returns (bool);
}

/// @notice Narrow hook surface needed to release the signal latch.
interface IHookAck {
    function acknowledge(uint64 requestId) external;
    function retryLatestTarget() external;
    function latestDesiredTarget() external view returns (int256);
    function epochId() external view returns (uint64);
    function epochParams(uint64 epochId)
        external
        view
        returns (uint256 hedgeRatioBps, uint256 driftBandBps, uint256 criticalDriftBps, uint64 cooldownSeconds);
}

/// @notice Destination-chain price used solely to bound venue execution.
/// @dev This must be the same mark/oracle domain that the hedge venue uses;
/// origin-pool spot prices are unsuitable for execution limits.
interface IExecutionPriceSource {
    function latestPriceWad() external view returns (uint256 priceWad, uint64 observedAt);
}
