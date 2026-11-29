// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {ArtemisCallbackTest} from "./ArtemisCallback.t.sol";
import {ArtemisCallback} from "../src-reactive/ArtemisCallback.sol";
import {IHedgeRequestSink} from "../src-reactive/interfaces/IOmniDependencies.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";

interface IAdapterSetup {
    function setController(address) external;
    function depositCollateral(uint256) external;
}

interface ITestAsset {
    function mint(address, uint256) external;
    function approve(address, uint256) external returns (bool);
}

interface ITestVenue {
    function setPrice(uint256) external;
}

/// Uses the real adapter compiled by the default (0.8.26) profile. Only the
/// venue, oracle and hook acknowledgement are local test doubles.
contract SettlementAdapterIntegrationTest is ArtemisCallbackTest {
    function test_replacementImportsConfirmedRequestAndAcknowledges() public {
        IHedgeRequestSink adapter = _realRequest();
        adapter.fulfill(1);
        ArtemisCallback previous = callback;
        callback = new ArtemisCallback(
            IPayable(payable(address(proxy))),
            reactive,
            address(adapter),
            address(epochs),
            address(hook),
            address(executionPrice)
        );
        vm.expectRevert(ArtemisCallback.InvalidSettlement.selector);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, false, uint64(block.timestamp));
        assertFalse(callback.settledRequest(1));
        callback.importRequest(previous, 1);
        IAdapterSetup(address(adapter)).setController(address(callback));
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, false, uint64(block.timestamp));
        assertTrue(callback.settledRequest(1));
        assertEq(hook.lastAcked(), SIGNAL_ID);
        assertEq(callback.signalExposureWad(1), previous.signalExposureWad(1));
        vm.expectRevert(ArtemisCallback.InvalidMigration.selector);
        callback.importRequest(previous, 1);
    }

    function test_replacementImportRequiresOwner() public {
        IHedgeRequestSink adapter = _realRequest();
        ArtemisCallback replacement = new ArtemisCallback(
            IPayable(payable(address(proxy))),
            reactive,
            address(adapter),
            address(epochs),
            address(hook),
            address(executionPrice)
        );
        vm.expectRevert(ArtemisCallback.InvalidMigration.selector);
        vm.prank(address(0xBAD));
        replacement.importRequest(callback, 1);
    }

    function test_replacementCannotImportOldEpoch() public {
        IHedgeRequestSink adapter = _realRequest();
        ArtemisCallback replacement = new ArtemisCallback(
            IPayable(payable(address(proxy))),
            reactive,
            address(adapter),
            address(epochs),
            address(hook),
            address(executionPrice)
        );
        epochs.setEpoch(2);
        vm.expectRevert(ArtemisCallback.InvalidMigration.selector);
        replacement.importRequest(callback, 1);
    }

    function test_replacementCannotImportDifferentAdapter() public {
        _realRequest();
        ArtemisCallback replacement = new ArtemisCallback(
            IPayable(payable(address(proxy))),
            reactive,
            address(sink),
            address(epochs),
            address(hook),
            address(executionPrice)
        );
        vm.expectRevert(ArtemisCallback.InvalidMigration.selector);
        replacement.importRequest(callback, 1);
    }

    function test_cronConfirmsRealAdapterWithoutOperator() public {
        IHedgeRequestSink adapter = _realRequest();
        vm.prank(address(proxy));
        callback.scheduledCheck(reactive, 2, uint64(block.timestamp));
        assertEq(adapter.pendingRequestId(), 0);
        assertEq(adapter.confirmedExposureWad(), -2e18);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 3, false, uint64(block.timestamp));
        assertTrue(callback.settledRequest(1));
        assertEq(hook.lastAcked(), SIGNAL_ID);
    }

    function test_cronExpiresRealAdapterWithoutOperator() public {
        IHedgeRequestSink adapter = _realRequest();
        vm.warp(block.timestamp + 101);
        vm.prank(address(proxy));
        callback.scheduledCheck(reactive, 2, uint64(block.timestamp));
        assertEq(adapter.pendingRequestId(), 0);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 3, true, uint64(block.timestamp));
        assertTrue(callback.settledRequest(1));
    }

    function _realRequest() internal returns (IHedgeRequestSink adapter) {
        address asset = deployCode("out/MockERC20.sol/MockERC20.json", abi.encode("USD", "USD", uint8(6), uint256(0)));
        address venue = deployCode("out/MockHedgeVenue.sol/MockHedgeVenue.json", abi.encode(asset));
        ITestVenue(venue).setPrice(2000e18);
        address target = deployCode(
            "out/UniPerpHedgeAdapter.sol/UniPerpHedgeAdapter.json",
            abi.encode(asset, venue, uint256(1), address(this), address(this), address(this))
        );
        ITestAsset(asset).mint(address(this), 20000e6);
        ITestAsset(asset).approve(target, 20000e6);
        IAdapterSetup(target).depositCollateral(20000e6);
        callback = new ArtemisCallback(
            IPayable(payable(address(proxy))), reactive, target, address(epochs), address(hook), address(executionPrice)
        );
        IAdapterSetup(target).setController(address(callback));
        vm.prank(address(proxy));
        callback.executeHedge(
            reactive,
            1,
            SIGNAL_ID,
            -2e18,
            3e18,
            2000e18,
            4000e6,
            uint64(block.timestamp + 100),
            uint64(block.timestamp),
            1,
            false,
            1e18
        );
        adapter = IHedgeRequestSink(target);
    }

    function test_realAdapterAlreadyConfirmedIsAcknowledgedOnce() public {
        IHedgeRequestSink adapter = _realRequest();
        adapter.fulfill(1); // emits the event that Reactive relays
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, false, uint64(block.timestamp));
        assertTrue(callback.settledRequest(1));
        assertEq(hook.lastAcked(), SIGNAL_ID);
        assertEq(adapter.confirmedExposureWad(), -2e18);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, false, uint64(block.timestamp));
    }

    function test_realAdapterPendingRequestCanStillBeSettled() public {
        IHedgeRequestSink adapter = _realRequest();
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, false, uint64(block.timestamp));
        assertTrue(callback.settledRequest(1));
        assertEq(adapter.confirmedExposureWad(), -2e18);
        assertEq(hook.lastAcked(), SIGNAL_ID);
    }

    function test_realAdapterPrematureExpiryDoesNotReleaseLatch() public {
        _realRequest();
        vm.expectRevert(bytes4(keccak256("BadExpiry()")));
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, true, uint64(block.timestamp));
        assertFalse(callback.settledRequest(1));
        assertEq(hook.lastAcked(), 0);
    }

    function test_realAdapterAlreadyExpiredIsAcknowledged() public {
        IHedgeRequestSink adapter = _realRequest();
        vm.warp(block.timestamp + 101);
        adapter.expire(1);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, true, uint64(block.timestamp));
        assertTrue(callback.settledRequest(1));
        assertEq(hook.lastAcked(), SIGNAL_ID);
    }

    function test_realAdapterConflictingOutcomeDoesNotReleaseLatch() public {
        IHedgeRequestSink adapter = _realRequest();
        adapter.fulfill(1);
        vm.expectRevert(ArtemisCallback.InvalidSettlement.selector);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 1, 2, true, uint64(block.timestamp));
        assertFalse(callback.settledRequest(1));
        assertEq(hook.lastAcked(), 0);
    }

    function test_realAdapterUnknownRequestRejected() public {
        _realRequest();
        vm.expectRevert(ArtemisCallback.InvalidSettlement.selector);
        vm.prank(address(proxy));
        callback.settleHedge(reactive, 99, 2, false, uint64(block.timestamp));
        assertFalse(callback.settledRequest(99));
        assertEq(hook.lastAcked(), 0);
    }
}
