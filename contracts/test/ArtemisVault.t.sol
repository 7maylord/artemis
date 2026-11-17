// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockCollateralAdapter, MockArtemisHook} from "../src/mocks/MockArtemisInfra.sol";
import {ArtemisVault} from "../src/ArtemisVault.sol";
import {EpochState, ManagedPosition} from "../src/types/ArtemisTypes.sol";

contract ArtemisVaultTest is Test {
    MockERC20 internal usdc;
    MockCollateralAdapter internal adapter;
    MockArtemisHook internal hook;
    ArtemisVault internal vault;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);

    uint256 internal constant ALICE = 6_000e6;
    uint256 internal constant BOB = 4_000e6;

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC", 6, 0);
        adapter = new MockCollateralAdapter(address(usdc));
        hook = new MockArtemisHook();
        vault = new ArtemisVault(address(usdc), address(adapter), address(hook), address(this));

        usdc.mint(alice, ALICE);
        usdc.mint(bob, BOB);
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
    }

    function _enrollAll() internal {
        vm.prank(alice);
        vault.enroll(ALICE);
        vm.prank(bob);
        vault.enroll(BOB);
    }

    function _stage() internal {
        ManagedPosition memory position = ManagedPosition({
            poolId: bytes32(uint256(1)),
            tickLower: -1000,
            tickUpper: 1000,
            liquidity: 1e18,
            token0IsEth: true,
            token0Decimals: 18,
            token1Decimals: 6
        });
        vault.stageActivation(7_000e6, 3_000e6, 2_000e18, 3600, keccak256("terms"), position, 6_500);
    }

    function test_fullEpochFlowWithProRataRedemption() public {
        _enrollAll();
        _stage();
        assertEq(uint256(vault.state()), uint256(EpochState.Activating));
        vault.executeActivation();
        assertEq(uint256(vault.state()), uint256(EpochState.Active));
        assertEq(adapter.deposited(), 3_000e6);
        assertTrue(hook.armed());

        vm.expectRevert(abi.encodeWithSelector(ArtemisVault.BadState.selector, EpochState.Enrolling, EpochState.Active));
        vm.prank(alice);
        vault.enroll(1e6);

        vault.beginClose();
        assertEq(uint256(vault.state()), uint256(EpochState.Closing));
        assertFalse(hook.armed());

        // Simulate unwind proceeds flowing back into the vault (LP assets + hedge P&L).
        usdc.mint(address(vault), 4_000e6);
        vault.finalizeEpoch(11_000e6);
        assertEq(uint256(vault.state()), uint256(EpochState.Settled));

        vm.expectRevert(ArtemisVault.LiabilityOutstanding.selector);
        vault.startNextEpoch();

        vm.prank(alice);
        vault.redeem(1);
        vm.prank(bob);
        vault.redeem(1);
        assertEq(usdc.balanceOf(alice), 6_600e6, "Alice gets pro-rata 60%");
        assertEq(usdc.balanceOf(bob), 4_400e6, "Bob gets pro-rata 40%");
        assertEq(vault.getEpoch(1).redeemed, 11_000e6);

        vm.prank(alice);
        vm.expectRevert(ArtemisVault.AlreadyRedeemed.selector);
        vault.redeem(1);

        vault.startNextEpoch();
        assertEq(uint256(vault.state()), uint256(EpochState.Enrolling));
        assertEq(vault.currentEpochId(), 2);
    }

    function test_activationFailureRefundsEveryParticipant() public {
        _enrollAll();
        _stage();
        vault.cancelActivation();
        assertEq(uint256(vault.state()), uint256(EpochState.Refunded));
        assertFalse(hook.armed());

        vm.prank(alice);
        vault.refund(1);
        vm.prank(bob);
        vault.refund(1);
        assertEq(usdc.balanceOf(alice), ALICE);
        assertEq(usdc.balanceOf(bob), BOB);
    }

    function test_enrollmentCancellationBeforeActivation() public {
        vm.prank(alice);
        vault.enroll(ALICE);
        vm.prank(alice);
        vault.cancelEnrollment();
        assertEq(vault.pendingEnrollment(), 0);
        assertEq(usdc.balanceOf(alice), ALICE);
    }

    function test_allocationMustEqualEnrollment() public {
        _enrollAll();
        ManagedPosition memory position;
        vm.expectRevert(ArtemisVault.BadAllocation.selector);
        vault.stageActivation(7_000e6, 2_000e6, 2_000e18, 3600, bytes32(uint256(1)), position, 6_500);
    }

    function test_directDonationCannotInflateShares() public {
        _enrollAll();
        // A direct transfer is a donation: it must not mint shares or raise entitlements.
        usdc.mint(address(vault), 500e6);
        _stage();
        vault.executeActivation();
        assertEq(vault.getEpoch(1).totalShares, ALICE + BOB);
    }

    function testFuzz_entitlementsConserveValue(uint256 aliceAmount, uint256 bobAmount) public {
        aliceAmount = bound(aliceAmount, 1e6, 1_000_000e6);
        bobAmount = bound(bobAmount, 1e6, 1_000_000e6);
        usdc.mint(alice, aliceAmount);
        usdc.mint(bob, bobAmount);
        vm.prank(alice);
        vault.enroll(aliceAmount);
        vm.prank(bob);
        vault.enroll(bobAmount);

        uint256 total = aliceAmount + bobAmount;
        uint256 margin = total / 3;
        ManagedPosition memory position;
        vault.stageActivation(total - margin, margin, 2_000e18, 3600, bytes32(uint256(1)), position, 6_500);
        vault.executeActivation();
        vault.beginClose();

        uint256 proceeds = total + total / 10; // 10% gain
        usdc.mint(address(vault), proceeds - (total - margin));
        vault.finalizeEpoch(proceeds);

        vm.prank(alice);
        vault.redeem(1);
        vm.prank(bob);
        vault.redeem(1);
        assertLe(vault.getEpoch(1).redeemed, proceeds, "redemptions bounded by distributable");
        assertGe(vault.getEpoch(1).redeemed, proceeds - 2, "rounding dust only");
    }
}
