// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {BaseHook} from "v4-hooks-public/src/base/BaseHook.sol";
import {HookMiner} from "v4-hooks-public/src/utils/HookMiner.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {ArtemisHook} from "../src/ArtemisHook.sol";
import {IExposureStateView} from "../src/interfaces/IArtemisInterfaces.sol";
import {MockStateView} from "../src/mocks/MockStateView.sol";
import {ManagedPosition} from "../src/types/ArtemisTypes.sol";
import {ExposureMath} from "../src/libraries/ExposureMath.sol";

/// @dev Exposes the internal hook callback so tests can drive it directly without
/// a full PoolManager swap fixture. Permission flags are still enforced by mining.
contract ArtemisHookHarness is ArtemisHook {
    constructor(IPoolManager manager, IExposureStateView stateView, address controller, address owner)
        ArtemisHook(manager, stateView, controller, owner)
    {}

    function trigger(PoolKey calldata key, SwapParams calldata params, bytes calldata hookData) external {
        _afterSwap(address(this), key, params, BalanceDelta.wrap(0), hookData);
    }
}

contract ArtemisHookTest is Test {
    uint256 private constant BPS = 10_000;
    int24 private constant LOWER = -1000;
    int24 private constant UPPER = 1000;

    MockStateView internal stateView;
    ArtemisHookHarness internal hook;
    address internal weth = address(0xEeee);
    address internal usdc = address(0xA0b8);
    address internal controller = address(0xC0FFEE);

    PoolKey internal key;
    ManagedPosition internal position;

    function setUp() public {
        stateView = new MockStateView();
        uint160 price = TickMath.getSqrtPriceAtTick(0);
        stateView.setSlot0(price, 0);

        bytes memory args = abi.encode(address(0), address(stateView), controller, address(this));
        (address hookAddress, bytes32 salt) =
            HookMiner.find(address(this), uint160(Hooks.AFTER_SWAP_FLAG), type(ArtemisHookHarness).creationCode, args);
        hook = new ArtemisHookHarness{salt: salt}(IPoolManager(address(0)), stateView, controller, address(this));
        require(address(hook) == hookAddress, "mined address mismatch");

        key = PoolKey({
            currency0: Currency.wrap(weth),
            currency1: Currency.wrap(usdc),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        PoolId poolId = PoolIdLibrary.toId(key);
        position = ManagedPosition({
            poolId: PoolId.unwrap(poolId),
            tickLower: LOWER,
            tickUpper: UPPER,
            liquidity: 1e18,
            token0IsEth: true,
            token0Decimals: 18,
            token1Decimals: 6
        });
    }

    function _arm() internal {
        vm.prank(controller);
        hook.armEpoch(1, position, 6_500);
    }

    function _expectedTarget(uint160 price) internal view returns (int256 exposure, int256 target) {
        exposure = ExposureMath.managedEthExposureWad(
            price,
            LOWER,
            UPPER,
            position.liquidity,
            position.token0IsEth,
            position.token0Decimals,
            position.token1Decimals
        );
        // forge-lint: disable-next-line(unsafe-typecast) -- hedge ratio and BPS are small bounded uints
        target = -(exposure * int256(hook.hedgeRatioBps()) / int256(BPS));
    }

    function _priceWad(uint160 priceX96) internal view returns (uint256) {
        return ExposureMath.priceWadFromSqrtPriceX96(
            priceX96, position.token0IsEth, position.token0Decimals, position.token1Decimals
        );
    }

    function _expectSignal(uint64 id, int256 target, uint256 exposure, uint256 priceWad, uint160 priceX96) internal {
        _expectSignalWithCritical(id, target, exposure, priceWad, priceX96, false);
    }

    function _expectSignalWithCritical(
        uint64 id,
        int256 target,
        uint256 exposure,
        uint256 priceWad,
        uint160 priceX96,
        bool critical
    ) internal {
        uint256 unhedged = ExposureMath.abs(int256(exposure) + target);
        vm.expectEmit(true, true, false, true, address(hook));
        emit ArtemisHook.HedgeTargetSet(
            1, id, target, exposure, priceWad, priceX96, uint64(block.timestamp), critical, unhedged
        );
    }

    function test_signalUsesRangeAwareExposureAndHedgeRatio() public {
        _arm();
        uint160 price = TickMath.getSqrtPriceAtTick(0);
        (int256 exposure, int256 target) = _expectedTarget(price);
        _expectSignal(1, target, uint256(exposure), _priceWad(price), price);
        vm.prank(address(0xBEEF));
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertEq(hook.lastSignaledTarget(), target);
        assertEq(hook.requestOutstanding(), true);
    }

    function test_cooldownSuppressesRepeatedSignals() public {
        hook.setParams(6_500, 0, 10_000, 60);
        _arm();
        uint160 price = TickMath.getSqrtPriceAtTick(0);
        (int256 exposure, int256 target) = _expectedTarget(price);
        _expectSignal(1, target, uint256(exposure), _priceWad(price), price);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        vm.prank(controller);
        hook.acknowledge(1);
        // Same timestamp: suppressed by cooldown.
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertEq(hook.nextRequestId(), 2, "no second signal inside cooldown");
        vm.warp(block.timestamp + 61);
        _expectSignal(2, target, uint256(exposure), _priceWad(price), price);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
    }

    function test_driftBandSuppressesSmallMovesButAllowsOutOfRangeUnwind() public {
        hook.setParams(6_500, 500, 10_000, 0);
        _arm();
        uint160 price0 = TickMath.getSqrtPriceAtTick(0);
        (int256 exposure0, int256 target0) = _expectedTarget(price0);
        _expectSignal(1, target0, uint256(exposure0), _priceWad(price0), price0);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        vm.prank(controller);
        hook.acknowledge(1);

        // Small move within band: no new signal.
        uint160 price1 = TickMath.getSqrtPriceAtTick(5);
        stateView.setSlot0(price1, 5);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertEq(hook.nextRequestId(), 2);

        // Out of range above: ETH exposure falls to zero -> zero target emitted.
        uint160 price2 = TickMath.getSqrtPriceAtTick(UPPER + 100);
        stateView.setSlot0(price2, UPPER + 100);
        (, int256 target2) = _expectedTarget(price2);
        assertEq(target2, 0);
        _expectSignalWithCritical(2, 0, 0, _priceWad(price2), price2, true);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
    }

    function test_outstandingRequestHoldsLatestUntilAcknowledged() public {
        hook.setParams(6_500, 0, 10_000, 0);
        _arm();
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), ""); // request 1
        assertEq(hook.requestOutstanding(), true);

        uint160 price2 = TickMath.getSqrtPriceAtTick(UPPER + 100);
        stateView.setSlot0(price2, UPPER + 100);
        (, int256 target2) = _expectedTarget(price2);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), ""); // no new event while outstanding
        assertEq(hook.nextRequestId(), 2);
        assertEq(hook.latestDesiredTarget(), target2, "latest target preserved");

        vm.prank(controller);
        hook.acknowledge(1);
        assertEq(hook.requestOutstanding(), false);
        _expectSignalWithCritical(2, target2, 0, _priceWad(price2), price2, true);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
    }

    function test_unwindEmitsZeroTargetIgnoringCooldown() public {
        hook.setParams(6_500, 10_000, 10_000, 1_000);
        _arm();
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        vm.warp(block.timestamp + 1);
        _expectSignal(2, 0, 0, 0, 0);
        vm.prank(controller);
        hook.unwind();
        assertEq(hook.active(), false);
    }

    function test_otherPoolAndDisarmedHookAreIgnored() public {
        _arm();
        PoolKey memory other = key;
        other.fee = 100;
        hook.trigger(other, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertEq(hook.nextRequestId(), 1);

        vm.prank(controller);
        hook.disarm();
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertEq(hook.nextRequestId(), 1);
    }

    function test_onlyControllerCanArm() public {
        vm.expectRevert(ArtemisHook.Unauthorized.selector);
        hook.armEpoch(1, position, 6_500);
    }

    function test_criticalDriftBypassesCooldown() public {
        hook.setParams(6_500, 0, 500, 3600);
        _arm();
        uint160 price0 = TickMath.getSqrtPriceAtTick(0);
        (int256 exposure0, int256 target0) = _expectedTarget(price0);
        _expectSignal(1, target0, uint256(exposure0), _priceWad(price0), price0);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        vm.prank(controller);
        hook.acknowledge(1);

        // Same timestamp would normally be blocked by the 1h cooldown, but the
        // target change exceeds the 5% critical threshold.
        uint160 price1 = TickMath.getSqrtPriceAtTick(UPPER + 100);
        stateView.setSlot0(price1, UPPER + 100);
        (, int256 target1) = _expectedTarget(price1);
        _expectSignalWithCritical(2, target1, 0, _priceWad(price1), price1, true);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertEq(hook.nextRequestId(), 3);
    }

    function test_epochParamsAreSnapshottedAtArm() public {
        hook.setParams(6_500, 0, 10_000, 60);
        _arm();
        (, uint256 band,, uint64 cooldown) = hook.epochParams(1);
        assertEq(cooldown, 60);

        // Changing templates after arming must not weaken the active epoch.
        hook.setParams(6_500, 0, 10_000, 3600);
        (,, uint256 critical, uint64 activeCooldown) = hook.epochParams(1);
        assertEq(activeCooldown, 60, "active epoch keeps its snapshot");
        assertEq(band, 0);
        assertEq(critical, 10_000);
    }

    function test_paramsAreBounded() public {
        vm.expectRevert(ArtemisHook.BadParams.selector);
        hook.setParams(6_500, 2_000, 1_000, 60); // critical below drift
        vm.expectRevert(ArtemisHook.BadParams.selector);
        hook.setParams(6_500, 200, 10_001, 60); // critical above BPS
        vm.expectRevert(ArtemisHook.BadParams.selector);
        hook.setParams(6_500, 200, 2_000, 1 days + 1);
    }

    function test_setAcknowledgerAndAcknowledge() public {
        vm.prank(controller);
        hook.setAcknowledger(address(this));
        assertEq(hook.acknowledger(), address(this));

        vm.expectRevert(ArtemisHook.NoRequestOutstanding.selector);
        hook.acknowledge(1);

        _arm();
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertTrue(hook.requestOutstanding());
        hook.acknowledge(1);
        assertFalse(hook.requestOutstanding());

        vm.prank(controller);
        vm.expectRevert(ArtemisHook.Unauthorized.selector);
        hook.setController(address(0xBAD));
    }

    function test_oldAcknowledgementCannotReleaseNewSignal() public {
        _arm();
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        vm.prank(controller);
        hook.acknowledge(1);
        vm.prank(controller);
        hook.armEpoch(2, position, 6500);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        for (uint64 id; id < 4; ++id) {
            if (id == 2) continue;
            vm.expectRevert(ArtemisHook.WrongSignal.selector);
            vm.prank(controller);
            hook.acknowledge(id);
            assertTrue(hook.requestOutstanding());
        }
        vm.prank(controller);
        hook.acknowledge(2);
        assertFalse(hook.requestOutstanding());
    }

    function test_setControllerOnceFromOwner() public {
        address owner = address(this);
        bytes memory args = abi.encode(address(0), address(stateView), owner, owner);
        (, bytes32 salt) =
            HookMiner.find(address(this), uint160(Hooks.AFTER_SWAP_FLAG), type(ArtemisHookHarness).creationCode, args);
        ArtemisHookHarness fresh = new ArtemisHookHarness{salt: salt}(IPoolManager(address(0)), stateView, owner, owner);
        assertEq(fresh.controller(), owner);
        fresh.setController(address(0xBEEF));
        assertEq(fresh.controller(), address(0xBEEF));
        vm.expectRevert(ArtemisHook.Unauthorized.selector);
        fresh.setController(address(0xCAFE));
    }

    function test_retryIsAuthenticatedAndBounded() public {
        vm.prank(controller);
        hook.setAcknowledger(address(this));
        vm.expectRevert(ArtemisHook.Unauthorized.selector);
        vm.prank(address(0xBAD));
        hook.retryLatestTarget();

        _arm();
        vm.warp(1_000);
        hook.retryLatestTarget();
        assertEq(hook.nextRequestId(), 2);
        assertEq(hook.lastRetryTime(), uint64(block.timestamp));
        assertEq(hook.lastSignaledTarget(), hook.latestDesiredTarget());
        assertTrue(hook.requestOutstanding());

        hook.retryLatestTarget();
        vm.warp(block.timestamp + 299);
        hook.retryLatestTarget();
        assertEq(hook.nextRequestId(), 2);

        vm.warp(block.timestamp + 1);
        hook.retryLatestTarget();
        assertEq(hook.nextRequestId(), 2, "outstanding signal cannot be replaced by retry");
    }

    function test_retrySkippedWhenInactiveOutstandingOrZeroPrice() public {
        vm.prank(controller);
        hook.setAcknowledger(address(this));

        // Inactive hook emits nothing.
        hook.retryLatestTarget();
        assertEq(hook.nextRequestId(), 1);

        _arm();
        vm.warp(1_000);
        stateView.setSlot0(1, 0);
        hook.retryLatestTarget();
        assertEq(hook.nextRequestId(), 1, "zero-derived price must not create a signal");
        assertEq(hook.lastRetryTime(), 1_000, "failed retry still consumes cooldown");

        stateView.setSlot0(TickMath.getSqrtPriceAtTick(0), 0);
        vm.warp(1_301);
        hook.retryLatestTarget();
        assertEq(hook.nextRequestId(), 2);
        assertTrue(hook.requestOutstanding());

        vm.warp(1_700);
        hook.retryLatestTarget();
        assertEq(hook.nextRequestId(), 2, "cannot retry while a signal is outstanding");
    }
}
