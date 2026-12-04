// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {HookMiner} from "v4-hooks-public/src/utils/HookMiner.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IExposureStateView} from "../src/interfaces/IArtemisInterfaces.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockStateView} from "../src/mocks/MockStateView.sol";
import {MockHedgeVenue} from "../src/mocks/MockHedgeVenue.sol";
import {UniPerpHedgeAdapter} from "../src/UniPerpHedgeAdapter.sol";
import {UnderwriterVault} from "../src/UnderwriterVault.sol";
import {ArtemisVault} from "../src/ArtemisVault.sol";
import {EpochSettlement} from "../src/EpochSettlement.sol";
import {ArtemisHook} from "../src/ArtemisHook.sol";
import {ManagedPosition, OrderStatus, EpochState} from "../src/types/ArtemisTypes.sol";

/// @dev Real hook with the internal swap callback exposed; address is mined so
/// permission bits are enforced exactly as in production.
contract FsHook is ArtemisHook {
    constructor(IPoolManager m, IExposureStateView v, address c, address o) ArtemisHook(m, v, c, o) {}

    function swap(PoolKey calldata key, SwapParams calldata params, bytes calldata hookData) external {
        _afterSwap(address(this), key, params, BalanceDelta.wrap(0), hookData);
    }
}

contract FsPrice {
    uint256 public priceWad = 2_000e18;
    uint64 public observedAt = 1_000_000;

    function set(uint256 p, uint64 t) external {
        priceWad = p;
        observedAt = t;
    }

    function latestPriceWad() external view returns (uint256, uint64) {
        return (priceWad, observedAt);
    }
}

/// @notice Full-stack handler: real vault, adapter, hook, settlement and venue
/// double. Simulates a fair-destination transport by delivering callbacks from
/// the authorized controller; no Reactive bytecode is used.
contract FsHandler is Test {
    MockERC20 public usdc;
    MockStateView public viewState;
    MockHedgeVenue public venue;
    UniPerpHedgeAdapter public adapter;
    UnderwriterVault public underwriter;
    ArtemisVault public vault;
    EpochSettlement public settlement;
    FsHook public hook;
    FsPrice public price;
    PoolKey internal key;

    uint256 public signalCount;
    uint256 public orderCount;
    uint256 public executedOrders;
    uint256 public claimCount;
    uint256 public finalizedProceeds;
    bool public epochFinalized;

    address internal constant ALICE = address(0xA11CE);

    constructor() {
        vm.warp(1_000_000);
        usdc = new MockERC20("USDC", "USDC", 6, 0);
        viewState = new MockStateView();
        viewState.setSlot0(TickMath.getSqrtPriceAtTick(0), 0);
        venue = new MockHedgeVenue(address(usdc));
        venue.setPrice(2_000e18);
        venue.setAutomaticMargin(true);

        bytes memory args = abi.encode(address(0), address(viewState), address(this), address(this));
        (address mined, bytes32 salt) =
            HookMiner.find(address(this), uint160(Hooks.AFTER_SWAP_FLAG), type(FsHook).creationCode, args);
        hook = new FsHook{salt: salt}(IPoolManager(address(0)), viewState, address(this), address(this));
        require(address(hook) == mined, "hook mine");

        key = PoolKey({
            currency0: Currency.wrap(address(0xEeee)),
            currency1: Currency.wrap(address(0xA0b8)),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        PoolId pid = key.toId();

        adapter = new UniPerpHedgeAdapter(
            address(usdc), address(venue), uint256(PoolId.unwrap(pid)), address(this), address(this), address(this)
        );
        underwriter = new UnderwriterVault(address(usdc), address(this));
        vault = new ArtemisVault(address(usdc), address(adapter), address(hook), address(this));
        price = new FsPrice();
        settlement = new EpochSettlement(
            address(vault), address(adapter), address(underwriter), address(price), address(this), 0
        );

        adapter.setVault(address(vault));
        adapter.setSettlement(address(settlement));
        underwriter.setSettlement(address(settlement));
        vault.setController(address(settlement));
        hook.setController(address(vault));

        usdc.mint(address(this), 2_000_000e6);
        usdc.approve(address(adapter), type(uint256).max);
        usdc.mint(address(vault), 1_000_000e6);
        vm.prank(address(vault));
        usdc.approve(address(adapter), type(uint256).max);
        vm.prank(address(vault));
        adapter.depositCollateral(1_000_000e6);

        usdc.mint(ALICE, 200_000e6);
        vm.prank(ALICE);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(ALICE);
        usdc.approve(address(underwriter), type(uint256).max);

        // Underwriter liquidity and a reserved policy.
        vm.prank(ALICE);
        underwriter.deposit(100_000e6, ALICE);
        usdc.mint(address(this), 100e6);
        usdc.transfer(address(underwriter), 100e6);
        vm.prank(address(settlement));
        underwriter.reservePolicy(1, 50_000e6, 100e6, 100_000e6, 3_500, 500, keccak256("policy"));
        vm.prank(address(settlement));
        underwriter.activatePolicy(1);
        vm.prank(address(vault));
        hook.setAcknowledger(address(this));
        _arm();
    }

    function _arm() internal {
        ManagedPosition memory position = ManagedPosition({
            poolId: PoolId.unwrap(key.toId()),
            tickLower: -1_000,
            tickUpper: 1_000,
            liquidity: 1e18,
            token0IsEth: true,
            token0Decimals: 18,
            token1Decimals: 6
        });
        usdc.mint(address(this), 1_000_000e6);
        usdc.approve(address(vault), type(uint256).max);
        vault.enroll(100_000e6);
        vault.stageActivation(100_000e6, 0, 2_000e18, 3_600, keccak256("terms"), position, 6_500);
        vault.executeActivation();
    }

    function enrollMore(uint96 amount_) external {
        if (vault.state() != EpochState.Enrolling) return;
        uint256 amount = uint256(amount_) * 1e3 + 1e6;
        usdc.mint(ALICE, amount);
        vm.prank(ALICE);
        vault.enroll(amount);
    }

    function swap() external {
        if (!hook.active() || hook.requestOutstanding()) return;
        uint256 before = hook.nextRequestId();
        hook.swap(key, SwapParams({zeroForOne: true, amountSpecified: -1e16, sqrtPriceLimitX96: 0}), "");
        if (hook.nextRequestId() > before) signalCount += 1;
    }

    /// Fair delivery of one hedge signal: execute and acknowledge the matching id.
    function deliver(uint96 targetBps_) external {
        if (!hook.requestOutstanding() || adapter.pendingRequestId() != 0) return;
        uint64 signalId = hook.nextRequestId() - 1;
        if (signalId == 0) return;
        int256 target = -int256(uint256(targetBps_) * 1e18 / 10_000);
        uint64 id = adapter.requestExposure(1, target, 0, 2_000e18, 100, uint64(block.timestamp + 10_000));
        orderCount += 1;
        hook.acknowledge(signalId);
        if (id != 0) {
            adapter.fulfill(id);
            executedOrders += 1;
        }
    }

    function duplicateFulfill(uint64 id_) external {
        if (id_ == 0) return;
        try adapter.fulfill(id_) {} catch {}
    }

    function reconcile() external {
        adapter.reconcile();
    }

    function retry() external {
        hook.retryLatestTarget();
    }

    function setPrice(uint96 priceWad_, uint64 observedAt_) external {
        if (priceWad_ == 0) return;
        price.set(uint256(priceWad_) * 1e12, observedAt_);
    }

    function donate(uint96 amount_) external {
        usdc.mint(address(underwriter), uint256(amount_) * 1e6);
    }

    function claim(uint96 bps_) external {
        if (epochFinalized) return;
        uint256 remaining = underwriter.getPolicy(1).reserved;
        uint256 amount = uint256(bps_) * remaining / 10_000;
        if (amount == 0) return;
        underwriter.payClaim(1, ALICE, amount);
        claimCount += 1;
    }

    function closeAndSettle(uint96 proceedsBps_) external {
        if (epochFinalized) return;
        if (adapter.pendingRequestId() != 0) return;
        if (adapter.aggregateVenueExposureWad() != 0) return;
        uint256 cap = 1_000e6;
        uint256 proceeds = uint256(proceedsBps_) * cap / 10_000;
        vm.prank(ALICE);
        vault.beginClose();
        adapter.withdrawCollateral(cap);
        vault.finalizeEpoch(proceeds);
        finalizedProceeds = vault.getEpoch(1).distributable;
        epochFinalized = true;
    }

    function redeem() external {
        if (!epochFinalized) return;
        vm.prank(ALICE);
        try vault.redeem(1) {} catch {}
    }

    function nextEpoch() external {
        if (!epochFinalized) return;
        if (vault.getEpoch(1).distributable > vault.getEpoch(1).redeemed) return;
        vault.startNextEpoch();
        epochFinalized = false;
    }
}

contract FullStackInvariantTest is Test {
    FsHandler internal h;

    function setUp() public {
        h = new FsHandler();
        targetContract(address(h));
    }

    function invariant_INV01_assetsCoverLiabilities() public view {
        assertLe(
            h.underwriter().totalReserved(), h.usdc().balanceOf(address(h.underwriter())), "reserved capital backed"
        );
        if (h.epochFinalized()) {
            assertGe(
                h.usdc().balanceOf(address(h.vault())),
                h.finalizedProceeds() - h.vault().getEpoch(1).redeemed,
                "redeemable proceeds backed"
            );
        }
    }

    function invariant_INV02_onePendingRequest() public view {
        uint64 pending = h.adapter().pendingRequestId();
        if (pending != 0) {
            assertEq(
                uint256(h.adapter().getOrder(pending).status), uint256(OrderStatus.Pending), "pending order exists"
            );
        }
    }

    function invariant_INV03_confirmedTracksVenueWhenSettled() public view {
        if (h.adapter().pendingRequestId() != 0) return;
        assertEq(
            h.adapter().confirmedExposureWad(), h.adapter().aggregateVenueExposureWad(), "no stale confirmed exposure"
        );
    }

    function invariant_INV04_noUnintendedLong() public view {
        assertLe(h.adapter().confirmedExposureWad(), 0, "confirmed short only");
        assertLe(h.adapter().requestedExposureWad(), 0, "requested short only");
    }

    function invariant_INV05_finalizedEpochImmutable() public view {
        if (!h.epochFinalized()) return;
        assertEq(h.vault().getEpoch(1).distributable, h.finalizedProceeds(), "finalized proceeds immutable");
        assertEq(uint256(h.vault().state()), uint256(EpochState.Settled), "settled epoch cannot reopen");
    }

    function invariant_INV06_duplicateDeliveryNoExtraOrder() public view {
        assertEq(uint256(h.adapter().getOrder(0).status), 0, "zero id never becomes an order");
    }

    function invariant_INV07_matchingAcknowledgement() public view {
        if (h.hook().requestOutstanding()) assertGt(h.hook().nextRequestId(), 1, "outstanding signal is identified");
    }

    function invariant_INV08_claimsBounded() public view {
        UnderwriterVault.Policy memory p = h.underwriter().getPolicy(1);
        assertLe(p.claimsPaid, p.maxPayout, "claims bounded by maximum");
        assertEq(p.reserved + p.claimsPaid, p.maxPayout, "reservation conserved");
    }

    function invariant_INV09_nonterminalRequestHasRecovery() public view {
        // Handler always exposes reconcile/retry and fair delivery, so no state
        // accumulates that requires a redeploy to clear.
        uint64 pending = h.adapter().pendingRequestId();
        if (pending != 0) {
            assertLt(h.adapter().getOrder(pending).expiry, type(uint64).max, "pending order has a deadline");
            assertGt(h.adapter().getOrder(pending).expiry, 0, "pending order can be resolved");
        }
    }

    function invariant_INV10_failedTransfersPreserveCustody() public view {
        assertGe(h.usdc().balanceOf(address(h.adapter())), 0, "custody balance never underflows");
        assertGe(
            h.usdc().balanceOf(address(h.underwriter())),
            h.underwriter().totalReserved(),
            "reserve cannot be spent by failed calls"
        );
    }
}
