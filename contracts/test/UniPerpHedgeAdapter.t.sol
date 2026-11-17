// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockHedgeVenue} from "../src/mocks/MockHedgeVenue.sol";
import {UniPerpHedgeAdapter} from "../src/UniPerpHedgeAdapter.sol";
import {OrderStatus} from "../src/types/ArtemisTypes.sol";

contract UniPerpHedgeAdapterTest is Test {
    MockERC20 internal usdc;
    MockHedgeVenue internal venue;
    UniPerpHedgeAdapter internal adapter;

    uint256 internal constant PRICE = 2_000e18;
    uint256 internal constant COLLATERAL = 20_000e6;

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC", 6, 0);
        venue = new MockHedgeVenue(address(usdc));
        venue.setPrice(PRICE);
        // Test contract acts as vault + controller + owner for this suite.
        adapter = new UniPerpHedgeAdapter(address(usdc), address(venue), 1, address(this), address(this), address(this));
        usdc.mint(address(this), COLLATERAL);
        usdc.approve(address(adapter), COLLATERAL);
        adapter.depositCollateral(COLLATERAL);
    }

    function _request(int256 target, uint256 collateralDelta) internal returns (uint64 id) {
        return adapter.requestExposure(7, target, collateralDelta, PRICE, 100, uint64(block.timestamp + 100));
    }

    function test_depositAndWithdrawCollateralWhenFlat() public {
        assertEq(usdc.balanceOf(address(venue)), COLLATERAL);
        assertEq(adapter.depositedCollateral(), COLLATERAL);
        adapter.withdrawCollateral(COLLATERAL);
        assertEq(adapter.depositedCollateral(), 0);
        assertEq(usdc.balanceOf(address(this)), COLLATERAL);
    }

    function test_openShortConfirmsOnlyFromVenueState() public {
        uint64 id = _request(-2e18, 4_000e6);
        assertEq(adapter.confirmedExposureWad(), 0, "submitted order is not confirmed exposure");
        assertEq(adapter.pendingRequestId(), id);
        assertEq(int256(venue.positionSizeWad(1)), 2e18);

        adapter.fulfill(id);
        assertEq(adapter.confirmedExposureWad(), -2e18);
        assertEq(adapter.pendingRequestId(), 0);
        assertEq(uint256(adapter.getOrder(id).status), uint256(OrderStatus.Confirmed));
    }

    function test_partialFillConfirmsActualSizeNotRequestedTarget() public {
        venue.setFillFractionBps(5_000); // 50% fills
        uint64 id = _request(-4e18, 4_000e6);
        adapter.fulfill(id);
        assertEq(int256(venue.positionSizeWad(1)), 2e18);
        assertEq(adapter.confirmedExposureWad(), -2e18, "confirmed must reflect partial fill");
    }

    function test_increaseAndDecreaseAndClose() public {
        uint64 id1 = _request(-2e18, 4_000e6);
        adapter.fulfill(id1);

        uint64 id2 = _request(-4e18, 4_000e6);
        adapter.fulfill(id2);
        assertEq(adapter.confirmedExposureWad(), -4e18);

        uint64 id3 = _request(-1e18, 0);
        adapter.fulfill(id3);
        assertEq(adapter.confirmedExposureWad(), -1e18);

        uint64 id4 = _request(0, 0);
        adapter.fulfill(id4);
        assertEq(adapter.confirmedExposureWad(), 0);
        assertEq(venue.ownedPositionCount(address(adapter)), 0);
    }

    function test_onlyOnePendingRequestAtATime() public {
        _request(-2e18, 4_000e6);
        vm.expectRevert(UniPerpHedgeAdapter.ActiveRequest.selector);
        _request(-3e18, 4_000e6);
    }

    function test_slippageBoundRevertsWhenPriceMovesAgainstShort() public {
        venue.setPrice(PRICE * 95 / 100); // price below minPriceWad: bad short entry
        vm.expectRevert(MockHedgeVenue.BadPrice.selector);
        _request(-2e18, 4_000e6);
    }

    function test_expiryReconcilesPartialFillAndClearsPending() public {
        venue.setFillFractionBps(2_500);
        uint64 id = adapter.requestExposure(7, -4e18, 4_000e6, PRICE, 100, uint64(block.timestamp + 10));
        vm.warp(block.timestamp + 11);
        adapter.expire(id);
        assertEq(uint256(adapter.getOrder(id).status), uint256(OrderStatus.Expired));
        assertEq(adapter.pendingRequestId(), 0);
        assertEq(adapter.confirmedExposureWad(), -1e18);
        assertEq(venue.ownedPositionCount(address(adapter)), 1, "partial position retained for explicit recovery");
    }

    function test_marginCheckRevertsWholeIncrease() public {
        adapter.setMinMarginRatioWad(2e18); // require 200% collateral
        vm.expectRevert(UniPerpHedgeAdapter.MarginTooLow.selector);
        _request(-2e18, 4_000e6);
        assertEq(venue.ownedPositionCount(address(adapter)), 0, "venue call rolled back");
        assertEq(adapter.pendingRequestId(), 0);
    }

    function test_withdrawalBlockedWhileExposureOpen() public {
        uint64 id = _request(-2e18, 4_000e6);
        adapter.fulfill(id);
        vm.expectRevert(UniPerpHedgeAdapter.NonzeroExposure.selector);
        adapter.withdrawCollateral(COLLATERAL);
    }

    function test_pauseBlocksRequestsButAllowsRecovery() public {
        uint64 id = _request(-2e18, 4_000e6);
        adapter.fulfill(id);
        adapter.setPaused(true);
        vm.expectRevert(UniPerpHedgeAdapter.Paused.selector);
        _request(-3e18, 4_000e6);
        adapter.emergencyCloseAll(type(uint256).max);
        assertEq(adapter.confirmedExposureWad(), 0);
    }

    function test_reconcileResyncsAfterExternalVenueMutation() public {
        uint64 id = _request(-2e18, 4_000e6);
        adapter.fulfill(id);
        // Simulate an external/venue-side position change in the local double.
        venue.setFillFractionBps(10_000);
        vm.prank(address(adapter));
        venue.increaseShort(1, 0, 1e18, 0);
        assertEq(adapter.confirmedExposureWad(), -2e18, "stale until reconciled");
        adapter.reconcile();
        assertEq(adapter.confirmedExposureWad(), -3e18);
    }
}
