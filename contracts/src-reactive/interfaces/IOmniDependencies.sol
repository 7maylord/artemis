// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

/// @notice Narrow destination-side surface of the Artemis hedge adapter.
/// @dev Declared here so the Omni contracts compile independently of the v4
/// contracts (which are pinned to Solidity 0.8.26).
interface IHedgeRequestSink {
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
}
