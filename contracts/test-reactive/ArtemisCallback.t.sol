// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {HedgeOrder, OrderStatus} from "../src/types/ArtemisTypes.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ArtemisCallback} from "../src-reactive/ArtemisCallback.sol";
import {
    IHedgeRequestSink,
    IEpochDeadline,
    IHookAck,
    IExecutionPriceSource
} from "../src-reactive/interfaces/IOmniDependencies.sol";

contract MockSink is IHedgeRequestSink {
    uint64 public pendingRequestId;
    mapping(uint64 => HedgeOrder) internal orders;

    function getOrder(uint64 id) external view returns (HedgeOrder memory) {
        return orders[id];
    }
    uint64 public nextId = 1;
    uint64 public lastRequestId;
    uint64 public fulfilledId;
    uint64 public expiredId;
    uint256 public reconciles;
    int256 public lastTarget;
    uint256 public lastExecutionPrice;

    function requestExposure(uint64, int256 targetWad_, uint256, uint256 ethPriceWad_, uint256, uint64)
        external
        override
        returns (uint64)
    {
        lastTarget = targetWad_;
        lastExecutionPrice = ethPriceWad_;
        lastRequestId = nextId++;
        orders[lastRequestId].requestId = lastRequestId;
        orders[lastRequestId].status = OrderStatus.Pending;
        return lastRequestId;
    }

    function fulfill(uint64 requestId_) external override {
        require(orders[requestId_].status == OrderStatus.Pending, "NotPending");
        orders[requestId_].status = OrderStatus.Confirmed;
        fulfilledId = requestId_;
    }

    function expire(uint64 requestId_) external override {
        require(orders[requestId_].status == OrderStatus.Pending, "NotPending");
        orders[requestId_].status = OrderStatus.Expired;
        expiredId = requestId_;
    }

    function reconcile() external override {
        ++reconciles;
    }

    function confirmedExposureWad() external view override returns (int256) {
        return lastTarget;
    }
}

contract MockEpochDeadline is IEpochDeadline {
    uint64 public epoch = 1;
    bool public due;

    function currentEpochId() external view override returns (uint64) {
        return epoch;
    }

    function epochCloseDue() external view override returns (bool) {
        return due;
    }

    function setEpoch(uint64 value) external {
        epoch = value;
    }

    function setDue(bool value) external {
        due = value;
    }
}

contract MockHookAck is IHookAck {
    uint64 public lastAcked;
    uint256 public retries;
    int256 public latestDesiredTarget;
    uint64 public epochId = 1;
    uint256 public bandBps = 200;

    function setTarget(int256 value) external {
        latestDesiredTarget = value;
    }

    function epochParams(uint64) external view override returns (uint256, uint256, uint256, uint64) {
        return (6_500, bandBps, 2_000, 60);
    }

    function acknowledge(uint64 requestId_) external override {
        lastAcked = requestId_;
    }

    function retryLatestTarget() external override {
        ++retries;
    }
}

contract MockExecutionPriceSource is IExecutionPriceSource {
    uint256 public priceWad = 2_000e18;
    uint64 public observedAt;
    bool public shouldRevert;

    function latestPriceWad() external view returns (uint256, uint64) {
        if (shouldRevert) revert("unavailable");
        return (priceWad, observedAt);
    }

    function set(uint256 priceWad_, uint64 observedAt_) external {
        priceWad = priceWad_;
        observedAt = observedAt_;
    }

    function setRevert(bool value) external {
        shouldRevert = value;
    }
}

contract MockProxy {
    /// @dev Simulates the proxy overwriting the first 160 bits of the payload
    /// with the reactive contract's address.
    function deliver(address reactive_, address target, bytes calldata payload) external {
        bytes memory p = payload;
        bytes20 sender = bytes20(reactive_);
        // Selector is 4 bytes; the address occupies the last 20 bytes of the
        // first 32-byte ABI word (12 bytes of left padding precede it).
        for (uint256 i; i < 20; ++i) {
            p[16 + i] = sender[i];
        }
        (bool ok,) = target.call(p);
        require(ok, "proxy call failed");
    }

    function callTarget(address target, bytes calldata payload) external {
        (bool ok,) = target.call(payload);
        require(ok, "proxy call failed");
    }
}

contract MockSystemContract {
    struct Callback {
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        bytes payload;
    }

    Callback[] public callbacks;

    function debt(address) external pure returns (uint256) {
        return 0;
    }

    function subscribe(uint256, address, uint256, uint256, uint256, uint256) external {}

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external {}

    receive() external payable {}

    function requestCallbackV_1_0(Callback memory config_) external {
        callbacks.push(config_);
    }

    function count() external view returns (uint256) {
        return callbacks.length;
    }
}

contract ArtemisCallbackTest is Test {
    MockProxy internal proxy;
    ArtemisCallback internal callback;
    MockSink internal sink;
    MockEpochDeadline internal epochs;
    MockHookAck internal hook;
    MockExecutionPriceSource internal executionPrice;

    address internal reactive = address(0xAAAA);
    address internal otherReactive = address(0xBBBB);
    uint64 internal constant SIGNAL_ID = 42;

    function setUp() public {
        vm.warp(1_000_000);
        proxy = new MockProxy();
        sink = new MockSink();
        epochs = new MockEpochDeadline();
        hook = new MockHookAck();
        executionPrice = new MockExecutionPriceSource();
        executionPrice.set(2_000e18, uint64(block.timestamp));
        callback = new ArtemisCallback(
            IPayable(payable(address(proxy))),
            reactive,
            address(sink),
            address(epochs),
            address(hook),
            address(executionPrice)
        );
    }

    /// Guard: price/observation age bounds must stay above the Chainlink feed's worst update gap (~75 min).
    function test_ageBoundsAreFeedCompatible() public view {
        assertGe(uint256(callback.MAX_EXECUTION_PRICE_AGE()), 3 hours);
        assertGe(callback.MAX_OBSERVATION_AGE(), 3 hours);
    }

    function test_onlyProxyCanDeliverCallbacks() public {
        vm.expectRevert();
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e17
        );
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e17
        );
        assertEq(sink.lastTarget(), -2e18);
    }

    function test_onlyAuthorizedReactiveInjectedAddressIsAccepted() public {
        bytes memory payload = abi.encodeWithSignature(
            "executeHedge(address,uint64,uint64,int256,uint256,uint256,uint256,uint64,uint64,uint64,bool,uint256)",
            otherReactive,
            uint64(1),
            SIGNAL_ID,
            int256(-2e18),
            uint256(3e18),
            uint256(2000e18),
            uint256(0),
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            uint64(1),
            false,
            uint256(1e18)
        );
        vm.expectRevert();
        proxy.callTarget(address(callback), payload);
    }

    function test_duplicateSignalAndStaleEpochAreSkipped() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e17
        );
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            2,
            false,
            1e17
        );
        assertEq(sink.nextId(), 2, "duplicate did not dispatch");

        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            2,
            99,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            3,
            false,
            1e17
        );
        assertEq(sink.nextId(), 2, "wrong epoch did not dispatch");
    }

    function test_expiredAndStaleObservationsAreSkipped() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            1,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp - 1),
            uint64(block.timestamp),
            1,
            false,
            1e17
        );
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            2,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp - 86_401),
            2,
            false,
            1e17
        );
        assertEq(sink.nextId(), 1);
    }

    function test_settlementReconcilesAndReleasesHookLatch() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e17
        );
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, false, uint64(block.timestamp));
        assertEq(sink.fulfilledId(), 1);
        assertEq(hook.lastAcked(), SIGNAL_ID);

        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 3, true, uint64(block.timestamp));
        assertEq(sink.expiredId(), 0, "duplicate settlement skipped");
    }

    function test_settlementMeasuresResidualAgainstSignalExposure() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );

        vm.expectEmit(true, false, false, true, address(callback));
        emit ArtemisCallback.HedgeSettled(1, SIGNAL_ID, false, uint64(block.timestamp), -2e18, 1e18);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, false, uint64(block.timestamp));
    }

    function test_usesDestinationExecutionPriceNotOriginPoolPrice() public {
        executionPrice.set(2_000e18, uint64(block.timestamp));
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            1_917e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        // The pool spot was 1,917; bounds must instead use the venue mark.
        assertEq(sink.lastTarget(), -2e18);
        assertEq(sink.lastExecutionPrice(), 2_000e18);
    }

    function test_staleExecutionPriceDoesNotSubmitOrder() public {
        executionPrice.set(2_000e18, uint64(block.timestamp - callback.MAX_EXECUTION_PRICE_AGE() - 1));
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            1_917e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        assertEq(sink.nextId(), 1, "stale execution mark must not submit an order");
        assertEq(hook.lastAcked(), SIGNAL_ID, "failed signal must release the latch");
        assertFalse(callback.executedSignal(SIGNAL_ID), "failed signal is not executed");
    }

    function test_revertingExecutionPriceReleasesLatchWithoutSubmitting() public {
        executionPrice.setRevert(true);
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            1_917e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        assertEq(sink.nextId(), 1, "unavailable price must not submit an order");
        assertEq(hook.lastAcked(), SIGNAL_ID, "unavailable price must release the latch");
    }

    function test_scheduledCheckReconcilesAndReportsCloseDue() public {
        epochs.setDue(true);
        hook.setTarget(-1e18); // owed: nothing confirmed yet
        vm.prank(address(proxy));
        callback.scheduledCheck(reactive, 7, uint64(block.timestamp));
        assertEq(sink.reconciles(), 1);
        assertEq(hook.retries(), 1, "cron requests a bounded hook retry");
    }

    /// WHY: an unguarded retry re-emitted an identical hedge every cooldown on live testnet
    /// and drained the reactive reserve. A converged hedge must not trigger another signal.
    function test_scheduledCheckSkipsRetryWhenConfirmedWithinBand() public {
        _confirm(-1e18);
        hook.setTarget(-1e18 - 1e15); // 0.1% off, inside the 2% band
        vm.prank(address(proxy));
        callback.scheduledCheck(reactive, 7, uint64(block.timestamp));
        assertEq(hook.retries(), 0, "converged hedge must not re-signal");
    }

    function test_scheduledCheckRetriesWhenDriftExceedsBand() public {
        _confirm(-1e18);
        hook.setTarget(-1.05e18); // ~4.8% of the 1.05 target, outside the 2% band
        vm.prank(address(proxy));
        callback.scheduledCheck(reactive, 7, uint64(block.timestamp));
        assertEq(hook.retries(), 1, "unfulfilled drift must still be retried");
    }

    function _confirm(int256 exposure) internal {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            exposure,
            3e18,
            1_917e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        assertEq(sink.confirmedExposureWad(), exposure, "mock sink confirmed");
    }

    function test_forgedCallbackViaProxyFails() public {
        bytes memory payload = abi.encodeWithSignature(
            "scheduledCheck(address,uint64,uint64)", otherReactive, uint64(1), uint64(block.timestamp)
        );
        vm.expectRevert();
        proxy.callTarget(address(callback), payload);
    }

    function test_expiredSettlementAndCoverDebt() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            77,
            -2e18,
            3e18,
            2000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e17
        );
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, true, uint64(block.timestamp));
        assertEq(sink.expiredId(), 1);
    }

    function test_expiredCallbackReleasesLatchWithoutSubmitting() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2_000e18,
            0,
            uint64(block.timestamp),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        assertEq(sink.nextId(), 1, "expired signal must not submit an order");
        assertEq(hook.lastAcked(), SIGNAL_ID, "expired signal releases the latch");
        assertFalse(callback.executedSignal(SIGNAL_ID));
    }

    function test_staleObservationCallbackReleasesLatchWithoutSubmitting() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2_000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp - 86_401),
            1,
            false,
            1e18
        );
        assertEq(sink.nextId(), 1);
        assertEq(hook.lastAcked(), SIGNAL_ID);
    }

    function test_staleEpochCallbackReleasesLatchWithoutSubmitting() public {
        epochs.setEpoch(2);
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2_000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        assertEq(sink.nextId(), 1);
        assertEq(hook.lastAcked(), SIGNAL_ID);
    }

    function test_settlementBeforeExecuteCannotMarkRequestSettled() public {
        vm.expectRevert(ArtemisCallback.InvalidSettlement.selector);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 1, false, uint64(block.timestamp));
        assertFalse(callback.settledRequest(1));
        assertEq(hook.lastAcked(), 0);
    }

    function test_duplicateSignalDoesNotReleaseAnotherLatch() public {
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2_000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        uint64 acked = hook.lastAcked();
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -3e18,
            3e18,
            2_000e18,
            0,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            2,
            false,
            1e18
        );
        assertEq(sink.nextId(), 2, "duplicate signal cannot submit twice");
        assertEq(hook.lastAcked(), acked, "duplicate signal cannot acknowledge another latch");
    }
}
