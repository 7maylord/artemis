// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts as RefLiquidityAmounts} from "@uniswap/v4-core/test/utils/LiquidityAmounts.sol";
import {ExposureMath} from "../src/libraries/ExposureMath.sol";

contract ExposureMathTest is Test {
    int24 internal constant LOWER = -1000;
    int24 internal constant UPPER = 1000;

    function test_amountsMatchReferenceInRange() public pure {
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(LOWER);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(UPPER);
        uint160 sqrtP = TickMath.getSqrtPriceAtTick(0);
        uint128 liquidity = 1_234_567_890;

        (uint256 ref0, uint256 ref1) = RefLiquidityAmounts.getAmountsForLiquidity(sqrtP, sqrtA, sqrtB, liquidity);
        (uint256 amount0, uint256 amount1) = ExposureMath.amountsForLiquidity(sqrtP, sqrtA, sqrtB, liquidity);

        assertEq(amount0, ref0, "amount0 matches reference");
        assertEq(amount1, ref1, "amount1 matches reference");
        assertGt(amount0, 0);
        assertGt(amount1, 0);
    }

    function test_amountsMatchReferenceOutOfRangeBelowAndAbove() public pure {
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(LOWER);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(UPPER);
        uint128 liquidity = 987_654_321;

        uint160 below = TickMath.getSqrtPriceAtTick(LOWER - 100);
        (uint256 ref0Below, uint256 ref1Below) =
            RefLiquidityAmounts.getAmountsForLiquidity(below, sqrtA, sqrtB, liquidity);
        (uint256 amount0Below, uint256 amount1Below) = ExposureMath.amountsForLiquidity(below, sqrtA, sqrtB, liquidity);
        assertEq(amount0Below, ref0Below);
        assertEq(amount1Below, ref1Below);
        assertEq(amount1Below, 0, "no quote token below range");

        uint160 above = TickMath.getSqrtPriceAtTick(UPPER + 100);
        (uint256 ref0Above, uint256 ref1Above) =
            RefLiquidityAmounts.getAmountsForLiquidity(above, sqrtA, sqrtB, liquidity);
        (uint256 amount0Above, uint256 amount1Above) = ExposureMath.amountsForLiquidity(above, sqrtA, sqrtB, liquidity);
        assertEq(amount0Above, ref0Above);
        assertEq(amount1Above, ref1Above);
        assertEq(amount0Above, 0, "no ETH above range");
    }

    function test_exposureWhenToken0IsEthAndDecimalsAreNormalized() public view {
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(LOWER);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(UPPER);
        uint160 sqrtP = TickMath.getSqrtPriceAtTick(0);
        uint128 liquidity = 5_000_000_000;

        // token0 = WETH (18 decimals), token1 = USDC (6 decimals)
        int256 exposure = ExposureMath.managedEthExposureWad(sqrtP, LOWER, UPPER, liquidity, true, 18, 6);
        (uint256 amount0,) = ExposureMath.amountsForLiquidity(sqrtP, sqrtA, sqrtB, liquidity);
        // forge-lint: disable-next-line(unsafe-typecast) -- amount0 comes from uint128 liquidity, far below int256 max
        assertEq(exposure, int256(amount0 * 1e18 / 1e18), "WAD of 18-decimal ETH equals raw amount");

        // token0 = USDC (6), token1 = WETH (18): exposure must come from amount1
        int256 reversed = ExposureMath.managedEthExposureWad(sqrtP, LOWER, UPPER, liquidity, false, 6, 18);
        (, uint256 amount1) = ExposureMath.amountsForLiquidity(sqrtP, sqrtA, sqrtB, liquidity);
        // forge-lint: disable-next-line(unsafe-typecast) -- amount1 comes from uint128 liquidity, far below int256 max
        assertEq(reversed, int256(amount1), "WAD of 18-decimal token1 equals raw amount");
    }

    function test_toWadHandlesSixAndEighteenDecimals() public pure {
        assertEq(ExposureMath.toWad(1_000_000, 6), 1e18, "1 USDC -> 1 WAD");
        assertEq(ExposureMath.toWad(2 * 1e18, 18), 2e18, "18 decimals unchanged");
        assertEq(ExposureMath.toWad(123, 0), 123e18, "whole units -> WAD");
    }

    function test_priceWadFromSqrtPriceHandlesBothTokenOrders() public pure {
        uint160 sqrtP = TickMath.getSqrtPriceAtTick(0); // raw price = 1
        // token0 ETH (18), token1 quote (6): 1 raw quote/raw ETH = 1e12 quote/ETH = 1e30 WAD
        assertEq(ExposureMath.priceWadFromSqrtPriceX96(sqrtP, true, 18, 6), 1e30);
        // token0 quote (6), token1 ETH (18): reciprocal is also 1 at tick 0
        assertEq(ExposureMath.priceWadFromSqrtPriceX96(sqrtP, false, 6, 18), 1e30);
    }

    function test_priceWadAtRealistic2000Price() public pure {
        // sqrt(2000e6 / 1e18) * 2^96, i.e. ~$2000 with 18dp ETH / 6dp quote.
        uint160 sqrtP = 3_543_191_142_285_914_205_922_034;
        assertApproxEqAbs(ExposureMath.priceWadFromSqrtPriceX96(sqrtP, true, 18, 6), 2_000e18, 10);
    }

    function test_zeroLiquidityHasZeroExposure() public view {
        assertEq(ExposureMath.managedEthExposureWad(TickMath.getSqrtPriceAtTick(0), LOWER, UPPER, 0, true, 18, 6), 0);
    }

    function testFuzz_amountsMatchReference(uint128 liquidity, int24 tickOffset) public pure {
        // Keep ticks valid and ordered; vary price across and around the range.
        int24 lower = int24(-2000 + int256(tickOffset % 1000));
        int24 upper = lower + 2000;
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(lower);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(upper);
        uint160 sqrtP = TickMath.getSqrtPriceAtTick(int24(lower + (tickOffset % 2500)));

        (uint256 ref0, uint256 ref1) = RefLiquidityAmounts.getAmountsForLiquidity(sqrtP, sqrtA, sqrtB, liquidity);
        (uint256 amount0, uint256 amount1) = ExposureMath.amountsForLiquidity(sqrtP, sqrtA, sqrtB, liquidity);
        assertEq(amount0, ref0);
        assertEq(amount1, ref1);
    }
}
