// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {IHedgeRequestSink, IEpochDeadline, IHookAck} from "./interfaces/IOmniDependencies.sol";

/// @title ArtemisCallback
/// @notice Destination-side dispatcher on Unichain Sepolia. Accepts only calls
/// from the configured callback proxy that carry the authorized reactive
/// contract as the injected first argument, then drives the adapter and hook.
contract ArtemisCallback is AbstractCallback {
    uint256 public constant MAX_OBSERVATION_AGE = 86_400; // allow cross-chain delivery latency

    IHedgeRequestSink public immutable sink;
    IEpochDeadline public immutable epochDeadline;
    IHookAck public immutable hook;
    address public immutable owner;

    mapping(uint64 => bool) public executedSignal;
    mapping(uint64 => bool) public settledRequest;
    mapping(uint64 => uint64) public requestBySignal;
    mapping(uint64 => uint64) public signalByRequest;
    mapping(uint64 => bool) public criticalByRequest;
    mapping(uint64 => uint256) public unhedgedAtSignal;
    uint64 public lastEpoch;

    event HedgeDispatched(
        uint64 indexed epochId,
        uint64 indexed signalId,
        uint64 dispatchId,
        uint64 requestId,
        int256 targetWad,
        uint256 observationTime,
        uint64 dispatchTime,
        uint64 expiry,
        bool criticalDrift,
        uint256 unhedgedWad
    );
    event HedgeSettled(
        uint64 indexed requestId,
        uint64 signalId,
        bool expired,
        uint64 settledTime,
        int256 confirmedWad,
        uint256 unhedgedAtConfirmation
    );
    event ScheduledCheckCompleted(uint64 dispatchId, uint64 observedAt, bool closeDue, uint64 completedAt);
    event Skipped(string reason);

    constructor(IPayable callbackProxy_, address callbackSender_, address sink_, address epochDeadline_, address hook_)
        payable
        AbstractCallback(callbackProxy_, callbackSender_)
    {
        sink = IHedgeRequestSink(sink_);
        epochDeadline = IEpochDeadline(epochDeadline_);
        hook = IHookAck(hook_);
        owner = msg.sender;
    }

    function coverDebt() external {
        _coverDebt();
    }

    /// @notice Submit the hedge instruction. Guards mirror the reactive-side checks:
    /// authentication, epoch identity, observation freshness and duplicate signals.
    function executeHedge(
        address reactive_,
        uint64 epochId_,
        uint64 signalId_,
        int256 targetWad_,
        uint256 ethPriceWad_,
        uint256 collateralDelta_,
        uint64 expiry_,
        uint64 observationTime_,
        uint64 dispatchId_,
        bool criticalDrift_,
        uint256 unhedgedWad_
    ) external onlyServiceProvider onlyCallbackSender(reactive_) {
        if (executedSignal[signalId_]) {
            emit Skipped("duplicate signal");
            return;
        }
        if (expiry_ <= block.timestamp) {
            emit Skipped("expired");
            return;
        }
        if (block.timestamp > observationTime_ + MAX_OBSERVATION_AGE) {
            emit Skipped("stale observation");
            return;
        }
        if (epochId_ != epochDeadline.currentEpochId()) {
            emit Skipped("stale epoch");
            return;
        }

        executedSignal[signalId_] = true;
        uint64 requestId = sink.requestExposure(epochId_, targetWad_, collateralDelta_, ethPriceWad_, 100, expiry_);
        requestBySignal[signalId_] = requestId;
        signalByRequest[requestId] = signalId_;
        criticalByRequest[requestId] = criticalDrift_;
        unhedgedAtSignal[requestId] = unhedgedWad_;
        lastEpoch = epochId_;
        emit HedgeDispatched(
            epochId_,
            signalId_,
            dispatchId_,
            requestId,
            targetWad_,
            observationTime_,
            uint64(block.timestamp),
            expiry_,
            criticalDrift_,
            unhedgedWad_
        );
    }

    /// @notice Reconcile a confirmed/expired venue request and release the hook latch.
    function settleHedge(address reactive_, uint64 requestId_, uint64, bool expired_, uint64)
        external
        onlyServiceProvider
        onlyCallbackSender(reactive_)
    {
        if (settledRequest[requestId_]) {
            emit Skipped("duplicate settlement");
            return;
        }
        settledRequest[requestId_] = true;
        if (expired_) {
            sink.expire(requestId_);
        } else {
            sink.fulfill(requestId_);
        }
        uint64 signalId = signalByRequest[requestId_];
        if (signalId != 0) hook.acknowledge(signalId);
        int256 confirmed = sink.confirmedExposureWad();
        // Signal-time inventory is the only authoritative exposure snapshot we
        // have at confirmation; report the residual against that same inventory.
        int256 residual = int256(unhedgedAtSignal[requestId_]) + confirmed;
        emit HedgeSettled(
            requestId_, signalId, expired_, uint64(block.timestamp), confirmed, residual < 0 ? 0 : uint256(residual)
        );
    }

    /// @notice Permissionless-style scheduled reconciliation, reached only via the
    /// authenticated proxy. Does not close the epoch: closing remains authorized.
    function scheduledCheck(address reactive_, uint64 dispatchId_, uint64 observedAt_)
        external
        onlyServiceProvider
        onlyCallbackSender(reactive_)
    {
        sink.reconcile();
        bool closeDue = epochDeadline.epochCloseDue();
        emit ScheduledCheckCompleted(dispatchId_, observedAt_, closeDue, uint64(block.timestamp));
    }
}
