// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockHedgeVenue} from "../src/mocks/MockHedgeVenue.sol";
import {MockArtemisHook} from "../src/mocks/MockArtemisInfra.sol";
import {UniPerpHedgeAdapter} from "../src/UniPerpHedgeAdapter.sol";
import {ArtemisVault} from "../src/ArtemisVault.sol";
import {UnderwriterVault} from "../src/UnderwriterVault.sol";
import {EpochSettlement, IPriceSource} from "../src/EpochSettlement.sol";
import {ManagedPosition} from "../src/types/ArtemisTypes.sol";

contract MockPriceSource is IPriceSource {
    uint256 public priceWad = 2_000e18;
    uint64 public observedAt = 1_000_000;

    function setPrice(uint256 value) external {
        priceWad = value;
    }

    function setObservedAt(uint64 value) external {
        observedAt = value;
    }

    function latestPriceWad() external view returns (uint256, uint64) {
        return (priceWad, observedAt);
    }
}

contract EpochSettlementTest is Test {
    MockERC20 internal usdc;
    MockHedgeVenue internal venue;
    MockArtemisHook internal hook;
    UniPerpHedgeAdapter internal adapter;
    ArtemisVault internal lpVault;
    UnderwriterVault internal underwriter;
    MockPriceSource internal priceSource;
    EpochSettlement internal settlement;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal controller = address(0xC0FFEE);
    uint256 internal constant ENTRY_PRICE = 2_000e18;
    uint256 internal constant ENTRY_CAPITAL = 15_000e6;
    uint256 internal constant PREMIUM = 37_500_000; // 25 bp of entry capital
    uint256 internal constant CAP = 750e6; // 5% of entry capital

    function setUp() public {
        vm.warp(1_000_000);
        usdc = new MockERC20("USD Coin", "USDC", 6, 0);
        venue = new MockHedgeVenue(address(usdc));
        venue.setPrice(ENTRY_PRICE);
        hook = new MockArtemisHook();
        adapter = new UniPerpHedgeAdapter(address(usdc), address(venue), 1, address(this), controller, address(this));

        lpVault = new ArtemisVault(address(usdc), address(adapter), address(hook), address(this));
        underwriter = new UnderwriterVault(address(usdc), address(this));
        priceSource = new MockPriceSource();
        priceSource.setObservedAt(uint64(block.timestamp));
        settlement = new EpochSettlement(
            address(lpVault), address(adapter), address(underwriter), address(priceSource), address(this), 0
        );

        adapter.setVault(address(lpVault));
        adapter.setSettlement(address(settlement));
        underwriter.setSettlement(address(settlement));
        lpVault.setController(address(settlement));

        usdc.mint(alice, 30_000e6);
        usdc.mint(bob, 20_000e6);
        vm.prank(alice);
        usdc.approve(address(lpVault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(lpVault), type(uint256).max);
        vm.prank(alice);
        usdc.approve(address(underwriter), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(underwriter), type(uint256).max);
    }

    function _enrollUnderwriters() internal {
        vm.prank(alice);
        underwriter.deposit(20_000e6, alice);
        vm.prank(bob);
        underwriter.deposit(10_000e6, bob);
    }

    function _enrollLps() internal {
        vm.prank(alice);
        lpVault.enroll(10_000e6);
        vm.prank(bob);
        lpVault.enroll(5_000e6);
    }

    function _activate() internal {
        settlement.arm(1, ENTRY_CAPITAL, ENTRY_PRICE, 3_500, 500, PREMIUM, keccak256("policy-1"));
        ManagedPosition memory position;
        lpVault.stageActivation(12_000e6, 3_000e6, ENTRY_PRICE, 3600, keccak256("lp-terms"), position, 6_500);
        lpVault.executeActivation();
        settlement.activate(1);
    }

    function _close(uint256 proceeds) internal {
        settlement.beginClose(1);
        settlement.reconcilePending();
        settlement.unwind();
        settlement.confirmUnwind();
        // Only capital actually held by the LP vault after unwind can be declared.
        proceeds = proceeds > usdc.balanceOf(address(lpVault)) ? usdc.balanceOf(address(lpVault)) : proceeds;
        settlement.recordValue(proceeds);
        settlement.finalize();
    }

    function test_noClaimReturnsFullProceeds() public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();
        require(underwriter.frozen(), "underwriter frozen while policy active");

        _close(15_000e6);
        EpochSettlement.Settlement memory s = settlement.getSettlement(1);
        // The enrollment premium is a strategy cost, so the HODL benchmark is
        // slightly above realized proceeds even with no market loss.
        assertEq(s.shortfall, PREMIUM);
        assertEq(s.payout, PREMIUM * 3_500 / 10_000);
        assertEq(lpVault.getEpoch(1).distributable, s.totalProceeds + s.payout);

        vm.prank(alice);
        lpVault.redeem(1);
        vm.prank(bob);
        lpVault.redeem(1);
        uint256 dist = lpVault.getEpoch(1).distributable;
        assertApproxEqAbs(usdc.balanceOf(alice), dist * 2 / 3, 1);
        assertApproxEqAbs(usdc.balanceOf(bob), 5_000e6 + dist / 3, 1);
        assertFalse(underwriter.frozen(), "unfrozen after settlement");
    }

    function test_partialClaimPaysCappedShareOfShortfall() public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();

        // ETH price halves: benchmark 7500, actual proceeds 7000 -> shortfall 500.
        priceSource.setPrice(1_000e18);
        _close(7_000e6);
        EpochSettlement.Settlement memory s = settlement.getSettlement(1);
        assertEq(s.benchmarkWad, 7_500e6);
        assertEq(s.shortfall, 500e6);
        assertEq(s.payout, 175e6, "35% of shortfall");
        assertEq(underwriter.getPolicy(1).claimsPaid, 175e6);
        assertEq(underwriter.getPolicy(1).reserved, 0, "unused reserve released at finalization");
    }

    function test_capHitNeverExceedsReservation() public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();

        priceSource.setPrice(500e18);
        _close(1_000e6);
        EpochSettlement.Settlement memory s = settlement.getSettlement(1);
        assertEq(s.benchmarkWad, 3_750e6);
        assertEq(s.shortfall, 2_750e6);
        assertEq(s.payout, CAP, "payout capped at 5% of entry capital");
        assertEq(underwriter.getPolicy(1).reserved, 0);
    }

    function test_activationCancellationRefundsPremiumAndReserve() public {
        _enrollUnderwriters();
        _enrollLps();
        uint256 before = usdc.balanceOf(address(lpVault));
        settlement.arm(1, ENTRY_CAPITAL, ENTRY_PRICE, 3_500, 500, PREMIUM, keccak256("policy-1"));
        assertEq(underwriter.getPolicy(1).reserved, CAP);

        settlement.cancelActivation(1);
        assertEq(usdc.balanceOf(address(lpVault)), before, "premium returned to LP vault");
        assertEq(underwriter.getPolicy(1).reserved, 0);
        assertFalse(underwriter.frozen());
        vm.expectRevert(
            abi.encodeWithSelector(
                EpochSettlement.BadState.selector, EpochSettlement.Step.Armed, EpochSettlement.Step.Idle
            )
        );
        settlement.activate(1);
    }

    function test_stalePriceBlocksSettlement() public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();
        settlement.beginClose(1);
        settlement.reconcilePending();
        settlement.unwind();
        settlement.confirmUnwind();
        vm.warp(block.timestamp + 1 days + 1);
        vm.expectRevert(EpochSettlement.BadPrice.selector);
        settlement.recordValue(15_000e6);
    }

    /// Guard: the price-age bound must stay above the feed's worst observed update gap (~75 min), with margin.
    /// Any future tightening below this makes settlement unreachable on the live feed.
    function test_priceAgeBoundIsFeedCompatible() public view {
        assertGe(settlement.MAX_PRICE_AGE(), 3 hours);
    }

    /// Why: the Chainlink feed on Unichain Sepolia updates every ~10 min (gaps up to ~75 min); a price a few
    /// hours old must still settle, otherwise recordValue is unreachable most of the time (the 60s regression).
    function test_priceWithinFeedCadenceStillSettles() public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();
        settlement.beginClose(1);
        settlement.reconcilePending();
        settlement.unwind();
        settlement.confirmUnwind();
        vm.warp(block.timestamp + 3 hours);
        settlement.recordValue(0);
    }

    function test_cannotReopenShortWhileClosing() public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();
        settlement.beginClose(1);
        require(adapter.paused(), "signals halted");
        vm.prank(controller);
        vm.expectRevert(UniPerpHedgeAdapter.Paused.selector);
        adapter.requestExposure(1, -1e18, 0, ENTRY_PRICE, 100, uint64(block.timestamp + 300));
    }

    function test_doublePayoutReverted() public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();
        priceSource.setPrice(500e18);
        _close(1_000e6);
        assertEq(settlement.currentEpoch(), 1);
        vm.prank(address(settlement));
        vm.expectRevert(abi.encodeWithSelector(UnderwriterVault.BadState.selector));
        underwriter.payClaim(1, address(lpVault), 1e6);
    }

    function test_donationCannotInflateUnderwriterShares() public {
        uint256 before = underwriter.totalSupply();
        usdc.mint(address(underwriter), 500e6);
        vm.prank(alice);
        underwriter.deposit(1_000e6, alice);
        assertGt(underwriter.totalSupply(), before, "depositor minted shares");
        assertLe(underwriter.totalSupply() - before, 1_001e6, "donation did not mint extra shares");
    }

    function testFuzz_payoutNeverExceedsCapAndReserve(uint256 priceWad, uint256 proceeds) public {
        _enrollUnderwriters();
        _enrollLps();
        _activate();
        priceWad = bound(priceWad, 100e18, 2_000e18);
        proceeds = bound(proceeds, 1_000e6, 15_000e6);
        priceSource.setPrice(priceWad);
        settlement.beginClose(1);
        settlement.reconcilePending();
        settlement.unwind();
        settlement.confirmUnwind();
        proceeds = proceeds > usdc.balanceOf(address(lpVault)) ? usdc.balanceOf(address(lpVault)) : proceeds;
        settlement.recordValue(proceeds);
        settlement.finalize();
        EpochSettlement.Settlement memory s = settlement.getSettlement(1);
        assertLe(s.payout, CAP);
        assertLe(s.payout, underwriter.getPolicy(1).claimsPaid + underwriter.getPolicy(1).reserved);
    }

    function test_unfrozenAndInsolventUnderwriterViews() public {
        assertGt(underwriter.maxDeposit(alice), 0);
        assertGt(underwriter.maxMint(alice), 0);
        assertEq(underwriter.maxRedeem(alice), 0);
        assertEq(underwriter.maxWithdraw(alice), 0);

        underwriter.markInsolvent(true);
        assertTrue(underwriter.insolvent());
        assertEq(underwriter.maxDeposit(alice), 0);
        assertEq(underwriter.maxMint(alice), 0);
        assertEq(underwriter.maxRedeem(alice), 0);
        assertEq(underwriter.maxWithdraw(alice), 0);
        underwriter.markInsolvent(false);
    }

    function test_vaultAdminViewsAndSetters() public {
        vm.prank(alice);
        lpVault.enroll(1_000e6);
        assertEq(lpVault.enrolledCount(), 1);
        assertEq(lpVault.epochCloseDue(), false);
        lpVault.setOwner(address(this));
        lpVault.setController(address(this));
        lpVault.setHookAcknowledger(address(0xBEEF));
        assertEq(adapter.freeCollateral(), 0);
        assertEq(adapter.getOrder(999).requestId, 0);
    }

    function test_reconcileExpiredAndStartNextEpoch() public {
        adapter.setMinMarginRatioWad(0);
        _enrollUnderwriters();
        _enrollLps();
        _activate();

        vm.prank(controller);
        uint64 id = adapter.requestExposure(1, -1e18, 0, ENTRY_PRICE, 100, uint64(block.timestamp + 10));
        assertEq(adapter.pendingRequestId(), id);
        settlement.beginClose(1);
        vm.expectRevert(EpochSettlement.RequestNotExpired.selector);
        settlement.reconcilePending();
        vm.warp(block.timestamp + 11);
        settlement.reconcilePending();
        assertEq(uint256(settlement.getSettlement(1).step), uint256(EpochSettlement.Step.Reconciled));

        settlement.unwind();
        settlement.confirmUnwind();
        settlement.recordValue(1_002e6);
        settlement.finalize();
        vm.prank(alice);
        lpVault.redeem(1);
        vm.prank(bob);
        lpVault.redeem(1);
        settlement.startNextEpoch();
        assertEq(lpVault.currentEpochId(), 2);
    }

    function test_emergencyCloseFlattensVenue() public {
        adapter.setMinMarginRatioWad(0);
        _enrollUnderwriters();
        _enrollLps();
        _activate();
        vm.prank(controller);
        adapter.requestExposure(1, -1e18, 0, ENTRY_PRICE, 100, uint64(block.timestamp + 300));
        assertLt(adapter.aggregateVenueExposureWad(), 0);
        settlement.emergencyClose(type(uint256).max);
        assertEq(adapter.aggregateVenueExposureWad(), 0);
    }

    function test_cancelActivationRefundPath() public {
        _enrollUnderwriters();
        _enrollLps();
        settlement.arm(1, ENTRY_CAPITAL, ENTRY_PRICE, 3_500, 500, PREMIUM, keccak256("terms"));
        settlement.cancelActivation(1);
        assertEq(underwriter.getPolicy(1).cancelled, true);
        assertEq(underwriter.getPolicy(1).reserved, 0);
    }
}
