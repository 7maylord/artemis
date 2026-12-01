// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {HedgeOrder, OrderStatus} from "../src/types/ArtemisTypes.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {IHedgeRequestSink, IEpochDeadline, IHookAck, IExecutionPriceSource} from "./interfaces/IOmniDependencies.sol";

/// @title ArtemisCallback
/// @notice Destination-side dispatcher on Unichain Sepolia. Accepts only calls
/// from the configured callback proxy that carry the authorized reactive
/// contract as the injected first argument, then drives the adapter and hook.
contract ArtemisCallback is AbstractCallback {
    uint256 public constant MAX_OBSERVATION_AGE = 86_400; // allow cross-chain delivery latency
    /// @dev Lasna/Unichain Sepolia feeds can update on multi-hour testnet cadence.
    /// Mainnet deployment must use a separately reviewed tighter build/configuration.
    uint64 public constant MAX_EXECUTION_PRICE_AGE = 24 hours;

    IHedgeRequestSink public immutable sink;
    IEpochDeadline public immutable epochDeadline;
    IHookAck public immutable hook;
    IExecutionPriceSource public immutable executionPriceSource;
    address public immutable owner;

    mapping(uint64 => bool) public executedSignal;
    mapping(uint64 => bool) public settledRequest;
    mapping(uint64 => uint64) public requestBySignal;
    mapping(uint64 => uint64) public signalByRequest;
    mapping(uint64 => bool) public criticalByRequest;
    mapping(uint64 => uint256) public signalExposureWad;
    mapping(uint64 => uint256) public unhedgedAtSignal;
    uint64 public lastEpoch;

    error InvalidSettlement();
    error InvalidMigration();

    event RequestImported(address indexed previous, uint64 indexed requestId, uint64 indexed signalId);

    /// @notice Copy an outstanding request's correlation before switching wiring.
    /// The owner must quiesce the old callback during the migration rehearsal.
    function importRequest(ArtemisCallback previous, uint64 requestId) external {
        if (msg.sender != owner) revert InvalidMigration();
        if (
            address(previous) == address(this) || address(previous.sink()) != address(sink)
                || address(previous.hook()) != address(hook)
                || address(previous.epochDeadline()) != address(epochDeadline)
        ) revert InvalidMigration();
        uint64 signalId = previous.signalByRequest(requestId);
        HedgeOrder memory order = sink.getOrder(requestId);
        if (
            requestId == 0 || signalId == 0 || order.requestId != requestId
                || order.epochId != epochDeadline.currentEpochId() || previous.settledRequest(requestId)
                || previous.requestBySignal(signalId) != requestId || !previous.executedSignal(signalId)
                || signalByRequest[requestId] != 0 || executedSignal[signalId]
        ) revert InvalidMigration();
        executedSignal[signalId] = true;
        requestBySignal[signalId] = requestId;
        signalByRequest[requestId] = signalId;
        criticalByRequest[requestId] = previous.criticalByRequest(requestId);
        signalExposureWad[requestId] = previous.signalExposureWad(requestId);
        unhedgedAtSignal[requestId] = previous.unhedgedAtSignal(requestId);
        lastEpoch = order.epochId;
        emit RequestImported(address(previous), requestId, signalId);
    }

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

    constructor(
        IPayable callbackProxy_,
        address callbackSender_,
        address sink_,
        address epochDeadline_,
        address hook_,
        address executionPriceSource_
    ) payable AbstractCallback(callbackProxy_, callbackSender_) {
        sink = IHedgeRequestSink(sink_);
        epochDeadline = IEpochDeadline(epochDeadline_);
        hook = IHookAck(hook_);
        executionPriceSource = IExecutionPriceSource(executionPriceSource_);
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
        uint256 signalExposureWad_,
        uint256, // origin pool price is for LP exposure evidence, never venue execution bounds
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
            // The signal is dead on arrival: release the latch so cron can
            // request a fresh target instead of leaving the strategy stuck.
            hook.acknowledge(signalId_);
            emit Skipped("expired");
            return;
        }
        if (block.timestamp > observationTime_ + MAX_OBSERVATION_AGE) {
            hook.acknowledge(signalId_);
            emit Skipped("stale observation");
            return;
        }
        if (epochId_ != epochDeadline.currentEpochId()) {
            hook.acknowledge(signalId_);
            emit Skipped("stale epoch");
            return;
        }

        uint64 requestId = _requestWithExecutionPrice(epochId_, targetWad_, collateralDelta_, expiry_);
        if (requestId == 0) {
            // No venue order exists. Release the hook latch so Cron can request
            // a new signal after the execution-price source recovers.
            hook.acknowledge(signalId_);
            emit Skipped("stale execution price");
            return;
        }

        executedSignal[signalId_] = true;
        requestBySignal[signalId_] = requestId;
        signalByRequest[requestId] = signalId_;
        criticalByRequest[requestId] = criticalDrift_;
        signalExposureWad[requestId] = signalExposureWad_;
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
        if (signalByRequest[requestId_] == 0) revert InvalidSettlement();
        HedgeOrder memory order = sink.getOrder(requestId_);
        OrderStatus expected = expired_ ? OrderStatus.Expired : OrderStatus.Confirmed;
        if (requestId_ == 0 || order.requestId != requestId_) revert InvalidSettlement();
        // Confirmation/expiry events are emitted after the adapter has already
        // transitioned. Only a pending order needs the transition performed here.
        if (order.status == OrderStatus.Pending) {
            if (expired_) sink.expire(requestId_);
            else sink.fulfill(requestId_);
            order = sink.getOrder(requestId_);
        }
        if (order.status != expected) revert InvalidSettlement();
        settledRequest[requestId_] = true;
        uint64 signalId = signalByRequest[requestId_];
        if (signalId != 0) hook.acknowledge(signalId);
        int256 confirmed = sink.confirmedExposureWad();
        // Compare with the exact signed LP exposure captured at signal time.
        // `unhedgedAtSignal` is absolute and must not be combined with a signed
        // hedge: doing so would understate the remaining risk.
        uint256 signalExposure = signalExposureWad[requestId_];
        uint256 unhedged = confirmed < 0
            ? _absSignedDifference(signalExposure, uint256(-confirmed))
            : signalExposure + uint256(confirmed);
        emit HedgeSettled(requestId_, signalId, expired_, uint64(block.timestamp), confirmed, unhedged);
    }

    /// @notice Permissionless-style scheduled reconciliation, reached only via the
    /// authenticated proxy. Does not close the epoch: closing remains authorized.
    function scheduledCheck(address reactive_, uint64 dispatchId_, uint64 observedAt_)
        external
        onlyServiceProvider
        onlyCallbackSender(reactive_)
    {
        uint64 pending = sink.pendingRequestId();
        if (pending != 0) {
            HedgeOrder memory order = sink.getOrder(pending);
            if (block.timestamp > order.expiry) sink.expire(pending);
            else sink.fulfill(pending);
        } else {
            sink.reconcile();
        }
        if (_retryOwed()) hook.retryLatestTarget();
        bool closeDue = epochDeadline.epochCloseDue();
        emit ScheduledCheckCompleted(dispatchId_, observedAt_, closeDue, uint64(block.timestamp));
    }

    /// @dev Cron retry is only for a hedge that was owed but never landed. Once confirmed
    /// exposure is within the hook's drift band of the desired target, retrying just emits
    /// an identical signal every cooldown and drains the reactive reserve.
    function _retryOwed() private view returns (bool) {
        int256 target = hook.latestDesiredTarget();
        int256 diff = target - sink.confirmedExposureWad();
        uint256 drift = diff < 0 ? uint256(-diff) : uint256(diff);
        (, uint256 bandBps,,) = hook.epochParams(hook.epochId());
        uint256 base = target < 0 ? uint256(-target) : uint256(target);
        return drift * 10_000 > base * bandBps;
    }

    function _absSignedDifference(uint256 lhs, uint256 rhs) private pure returns (uint256) {
        return lhs >= rhs ? lhs - rhs : rhs - lhs;
    }

    function _requestWithExecutionPrice(uint64 epochId_, int256 targetWad_, uint256 collateralDelta_, uint64 expiry_)
        private
        returns (uint64 requestId)
    {
        uint256 priceWad;
        uint64 observedAt;
        try executionPriceSource.latestPriceWad() returns (uint256 priceWad_, uint64 observedAt_) {
            priceWad = priceWad_;
            observedAt = observedAt_;
        } catch {
            return 0;
        }
        if (priceWad == 0 || observedAt > block.timestamp || block.timestamp - observedAt > MAX_EXECUTION_PRICE_AGE) {
            return 0;
        }
        return sink.requestExposure(epochId_, targetWad_, collateralDelta_, priceWad, 100, expiry_);
    }
}
