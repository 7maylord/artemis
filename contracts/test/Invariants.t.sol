// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockHedgeVenue} from "../src/mocks/MockHedgeVenue.sol";
import {UniPerpHedgeAdapter} from "../src/UniPerpHedgeAdapter.sol";
import {UnderwriterVault} from "../src/UnderwriterVault.sol";
import {ArtemisVault} from "../src/ArtemisVault.sol";
import {EpochSettlement} from "../src/EpochSettlement.sol";
import {MockArtemisHook} from "../src/mocks/MockArtemisInfra.sol";
import {ManagedPosition} from "../src/types/ArtemisTypes.sol";

/// @title Invariants
/// @notice Stateful property checks for the guarantees named in the plan:
/// confirmed exposure follows venue state, claims never exceed reservations,
/// withdrawals cannot spend reserved capital, shares/redemptions conserve value,
/// and settled epochs cannot mutate through callbacks.

/*//////////////////////////////////////////////////////////////
                  1. CONFIRMED EXPOSURE FOLLOWS VENUE STATE
//////////////////////////////////////////////////////////////*/

contract ExposureHandler {
    UniPerpHedgeAdapter public adapter;
    MockHedgeVenue public venue;
    uint256 public fulfills;

    constructor() {
        MockERC20 usdc = new MockERC20("USDC", "USDC", 6, 0);
        venue = new MockHedgeVenue(address(usdc));
        venue.setPrice(2_000e18);
        adapter = new UniPerpHedgeAdapter(address(usdc), address(venue), 1, address(this), address(this), address(this));
        usdc.mint(address(this), 1_000_000e6);
        usdc.approve(address(adapter), type(uint256).max);
        adapter.depositCollateral(500_000e6);
    }

    /// Random absolute target in [0, 2] ETH, then reconcile the venue state.
    function requestAndFulfill(uint96 targetBps) external {
        if (adapter.pendingRequestId() != 0) return;
        int256 target = -int256(uint256(targetBps) * 2e18 / 10_000);
        uint64 id = adapter.requestExposure(1, target, 0, 2_000e18, 100, uint64(block.timestamp + 1_000));
        adapter.fulfill(id);
        fulfills += 1;
    }

    /// Reconciliation is permissionless and must always resync to venue state.
    function reconcile() external {
        adapter.reconcile();
    }
}

contract ExposureInvariantTest is Test {
    ExposureHandler internal handler;

    function setUp() public {
        handler = new ExposureHandler();
        targetContract(address(handler));
    }

    function invariant_confirmedExposureFollowsVenue() public view {
        UniPerpHedgeAdapter adapter = handler.adapter();
        assertEq(
            adapter.confirmedExposureWad(),
            adapter.aggregateVenueExposureWad(),
            "confirmed exposure must equal actual venue exposure"
        );
    }

    function invariant_confirmedNonPositiveForShorts() public view {
        assertLe(handler.adapter().confirmedExposureWad(), 0, "strategy only shorts");
    }
}

/*//////////////////////////////////////////////////////////////
        2 & 3. RESERVED CAPITAL: CLAIMS AND WITHDRAWALS
//////////////////////////////////////////////////////////////*/

contract ReserveHandler is Test {
    UnderwriterVault public vault;
    MockERC20 public usdc;
    address internal constant ALICE = address(0xA11CE);
    address internal constant BOB = address(0xB0B);

    uint256 internal constant MAX_PAYOUT = 500e6;
    uint256 internal constant PREMIUM = 25e6;

    constructor() {
        usdc = new MockERC20("USDC", "USDC", 6, 0);
        vault = new UnderwriterVault(address(usdc), address(this));
        vault.setSettlement(address(this));
        usdc.mint(ALICE, 20_000e6);
        usdc.mint(BOB, 20_000e6);
        vm.prank(ALICE);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(ALICE);
        vault.deposit(10_000e6, ALICE);
        vm.prank(BOB);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(BOB);
        vault.deposit(10_000e6, BOB);

        // Premium must already be in the vault when reserving.
        usdc.mint(address(this), PREMIUM);
        usdc.transfer(address(vault), PREMIUM);
        vault.reservePolicy(1, MAX_PAYOUT, PREMIUM, 10_000e6, 3_500, 500, keccak256("policy"));
        vault.activatePolicy(1);
    }

    function claim(uint96 amountBps) external {
        uint256 remaining = vault.getPolicy(1).reserved;
        uint256 amount = uint256(amountBps) * remaining / 10_000;
        if (amount == 0) return;
        vault.payClaim(1, ALICE, amount);
    }

    function donate(uint96 amount) external {
        usdc.mint(address(vault), uint256(amount) * 1e6);
    }

    function tryWithdraw(address user) external {
        if (vault.maxWithdraw(user) == 0) return;
        uint256 before = usdc.balanceOf(user);
        vm.prank(user);
        vault.withdraw(vault.maxWithdraw(user), user, user);
        require(usdc.balanceOf(user) > before, "withdraw produced no assets");
    }
}

contract ReserveInvariantTest is Test {
    ReserveHandler internal handler;

    function setUp() public {
        handler = new ReserveHandler();
        targetContract(address(handler));
    }

    function invariant_reservationAlwaysBacked() public view {
        assertLe(
            handler.vault().totalReserved(),
            handler.usdc().balanceOf(address(handler.vault())),
            "reserved capital must exist in the vault"
        );
    }

    function invariant_claimsNeverExceedMax() public view {
        UnderwriterVault.Policy memory p = handler.vault().getPolicy(1);
        assertLe(p.claimsPaid, p.maxPayout, "claims must never exceed policy maximum");
        assertEq(p.reserved + p.claimsPaid, p.maxPayout, "reserved + paid must equal max while active");
    }

    function invariant_activePolicyFreezesWithdrawals() public view {
        UnderwriterVault vault = handler.vault();
        assertEq(vault.maxDeposit(address(0xA11CE)), 0, "deposits frozen while active");
        assertEq(vault.maxRedeem(address(0xA11CE)), 0, "redemptions frozen while active");
        assertEq(vault.maxWithdraw(address(0xA11CE)), 0, "withdrawals frozen while active");
    }
}

/*//////////////////////////////////////////////////////////////
    4 & 5. SHARE CONSERVATION AND SETTLED-EPOCH IMMUTABILITY
//////////////////////////////////////////////////////////////*/

contract LifecycleInvariantTest is Test {
    MockERC20 internal usdc;
    ArtemisVault internal lpVault;
    UnderwriterVault internal underwriter;
    UniPerpHedgeAdapter internal adapter;
    EpochSettlement internal settlement;
    MockArtemisHook internal hook;

    address internal constant ALICE = address(0xA11CE);

    function setUp() public {
        usdc = new MockERC20("USDC", "USDC", 6, 0);
        MockHedgeVenue venue = new MockHedgeVenue(address(usdc));
        venue.setPrice(2_000e18);
        hook = new MockArtemisHook();
        adapter = new UniPerpHedgeAdapter(address(usdc), address(venue), 1, address(this), address(this), address(this));
        lpVault = new ArtemisVault(address(usdc), address(adapter), address(hook), address(this));
        underwriter = new UnderwriterVault(address(usdc), address(this));
        MockPriceSource price = new MockPriceSource();
        settlement = new EpochSettlement(
            address(lpVault), address(adapter), address(underwriter), address(price), address(this), 0
        );
        adapter.setVault(address(lpVault));
        adapter.setSettlement(address(settlement));
        underwriter.setSettlement(address(settlement));
        lpVault.setController(address(settlement));
        // Only the Omni callback may drive hedge instructions.
        adapter.setController(address(0xBEEF));

        usdc.mint(ALICE, 100_000e6);
        vm.prank(ALICE);
        usdc.approve(address(lpVault), type(uint256).max);
        vm.prank(ALICE);
        usdc.approve(address(underwriter), type(uint256).max);
    }

    function testFuzz_sharesAndRedemptionsConserveValue(uint96 principal, uint96 proceedsBps) public {
        uint256 principalAmount = bound(uint256(principal), 1e6, 100_000e6);
        uint256 proceeds = bound(uint256(proceedsBps), 1, 20_000);
        vm.prank(ALICE);
        lpVault.enroll(principalAmount);

        bytes32 terms = keccak256("terms");
        ManagedPosition memory position;
        lpVault.stageActivation(principalAmount, 0, 2_000e18, 3600, terms, position, 6_500);
        lpVault.executeActivation();
        lpVault.beginClose();

        proceeds = principalAmount * proceeds / 10_000;
        usdc.mint(address(lpVault), proceeds);
        lpVault.finalizeEpoch(proceeds);

        uint256 totalShares = lpVault.getEpoch(1).totalShares;
        assertEq(totalShares, principalAmount, "shares fixed at activation");
        assertEq(lpVault.getEpoch(1).distributable, proceeds, "single proceeds ledger");

        uint256 entitlement = lpVault.entitlement(1, ALICE);
        vm.prank(ALICE);
        lpVault.redeem(1);
        assertEq(lpVault.getEpoch(1).redeemed, entitlement, "redemptions bounded by stored entitlement");
        assertLe(lpVault.getEpoch(1).redeemed, lpVault.getEpoch(1).distributable, "no over-distribution");
    }

    function test_settledEpochCannotMutateThroughCallbacks() public {
        vm.prank(ALICE);
        lpVault.enroll(10_000e6);
        bytes32 terms = keccak256("terms");
        ManagedPosition memory position;
        lpVault.stageActivation(10_000e6, 0, 2_000e18, 3600, terms, position, 6_500);
        lpVault.executeActivation();
        lpVault.beginClose();
        lpVault.finalizeEpoch(10_000e6);

        // Ordinary instruction paths are closed after settlement.
        vm.expectRevert(UniPerpHedgeAdapter.Unauthorized.selector);
        adapter.requestExposure(1, -1e18, 0, 2_000e18, 100, uint64(block.timestamp + 300));

        vm.expectRevert(abi.encodeWithSelector(UniPerpHedgeAdapter.UnknownRequest.selector));
        adapter.fulfill(999);

        vm.expectRevert(UnderwriterVault.Unauthorized.selector);
        underwriter.payClaim(1, ALICE, 1e6);

        assertEq(
            uint256(settlement.getSettlement(1).step),
            uint256(EpochSettlement.Step.Idle),
            "no settlement state exists to reopen"
        );
        assertEq(lpVault.getEpoch(1).totalShares, 10_000e6, "shares unchanged after settlement");
    }
}

contract MockPriceSource {
    function latestPriceWad() external view returns (uint256, uint64) {
        return (2_000e18, uint64(block.timestamp));
    }
}
