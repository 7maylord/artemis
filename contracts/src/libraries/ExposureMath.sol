// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

/// @title ExposureMath
/// @notice Range-aware ETH exposure of a concentrated v4 LP position, with explicit
/// token-order and decimal handling. All exposures are signed WAD (1e18) values;
/// positive means long ETH, negative means short ETH.
/// @dev Amount formulas mirror the canonical Uniswap v3 LiquidityAmounts math and
/// round down so the hedge target never overstates the managed inventory.
library ExposureMath {
    uint256 internal constant WAD = 1e18;

    /// @notice ETH amount (raw token units) held by `liquidity` when token0 is ETH.
    function _amount0ForLiquidity(uint160 sqrtAX96, uint160 sqrtBX96, uint128 liquidity)
        internal
        pure
        returns (uint256)
    {
        unchecked {
            if (sqrtAX96 > sqrtBX96) (sqrtAX96, sqrtBX96) = (sqrtBX96, sqrtAX96);
            // amount0 = L * 2^96 * (sqrtB - sqrtA) / (sqrtB * sqrtA)
            return
                FullMath.mulDiv(uint256(liquidity) << FixedPoint96.RESOLUTION, sqrtBX96 - sqrtAX96, sqrtBX96) / sqrtAX96;
        }
    }

    /// @notice Non-ETH ("quote") amount (raw token units) held by `liquidity`.
    function _amount1ForLiquidity(uint160 sqrtAX96, uint160 sqrtBX96, uint128 liquidity)
        internal
        pure
        returns (uint256)
    {
        unchecked {
            if (sqrtAX96 > sqrtBX96) (sqrtAX96, sqrtBX96) = (sqrtBX96, sqrtAX96);
            // amount1 = L * (sqrtB - sqrtA) / 2^96
            return FullMath.mulDiv(liquidity, sqrtBX96 - sqrtAX96, FixedPoint96.Q96);
        }
    }

    /// @notice Raw token amounts held by a concentrated position at a given price.
    /// @return amount0 raw token0 amount, amount1 raw token1 amount.
    function amountsForLiquidity(uint160 sqrtPriceX96, uint160 sqrtAX96, uint160 sqrtBX96, uint128 liquidity)
        internal
        pure
        returns (uint256 amount0, uint256 amount1)
    {
        if (sqrtAX96 > sqrtBX96) (sqrtAX96, sqrtBX96) = (sqrtBX96, sqrtAX96);
        if (sqrtPriceX96 <= sqrtAX96) {
            amount0 = _amount0ForLiquidity(sqrtAX96, sqrtBX96, liquidity);
        } else if (sqrtPriceX96 < sqrtBX96) {
            amount0 = _amount0ForLiquidity(sqrtPriceX96, sqrtBX96, liquidity);
            amount1 = _amount1ForLiquidity(sqrtAX96, sqrtPriceX96, liquidity);
        } else {
            amount1 = _amount1ForLiquidity(sqrtAX96, sqrtBX96, liquidity);
        }
    }

    /// @notice Convert a raw token amount to WAD using the token's decimals.
    /// @dev Rounds down on division so liabilities are never overstated.
    function toWad(uint256 rawAmount, uint8 decimals) internal pure returns (uint256) {
        if (decimals == 18 || rawAmount == 0) return rawAmount;
        if (decimals < 18) return rawAmount * (10 ** (18 - decimals));
        return rawAmount / (10 ** (decimals - 18));
    }

    /// @notice Signed WAD ETH exposure of a managed concentrated LP position.
    /// @param sqrtPriceX96 Current pool sqrt price (Q64.96).
    /// @param tickLower Lower tick of the position.
    /// @param tickUpper Upper tick of the position.
    /// @param liquidity Position liquidity.
    /// @param token0IsEth True when the pool's token0 is the ETH-denominated asset.
    /// @param token0Decimals Decimals of token0 (used only if it is ETH).
    /// @param token1Decimals Decimals of token1 (used only if it is ETH).
    /// @return exposureWad Positive ETH held; zero when the position is entirely
    /// in the quote token (out of range above for token0=ETH setups).
    function managedEthExposureWad(
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper,
        uint128 liquidity,
        bool token0IsEth,
        uint8 token0Decimals,
        uint8 token1Decimals
    ) internal pure returns (int256 exposureWad) {
        if (liquidity == 0) return 0;
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(tickLower);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(tickUpper);
        (uint256 amount0, uint256 amount1) = amountsForLiquidity(sqrtPriceX96, sqrtA, sqrtB, liquidity);
        uint256 ethRaw = token0IsEth ? amount0 : amount1;
        uint8 ethDecimals = token0IsEth ? token0Decimals : token1Decimals;
        exposureWad = int256(toWad(ethRaw, ethDecimals));
    }

    /// @notice Derive a WAD quote-per-ETH price from a v4 sqrt price.
    /// @dev Supports both token orders. Assumes standard tokens with <= 18 decimals.
    function priceWadFromSqrtPriceX96(
        uint160 sqrtPriceX96,
        bool token0IsEth,
        uint8 token0Decimals,
        uint8 token1Decimals
    ) internal pure returns (uint256) {
        require(token0Decimals <= 18 && token1Decimals <= 18, "bad decimals");
        if (token0IsEth) {
            // Scale before the division: rawPrice (token1_raw/token0_raw) can be
            // far below 1 for 18dp/6dp pairs, so dividing first would floor to 0.
            uint256 scale = 10 ** (18 + token0Decimals - token1Decimals);
            require(sqrtPriceX96 <= type(uint256).max / scale, "price overflow");
            return FullMath.mulDiv(sqrtPriceX96, sqrtPriceX96 * scale, uint256(1) << 192);
        }
        // Inverse: quote is token0, ETH is token1. Split the division to avoid overflow.
        uint256 inverseScale = 10 ** (18 + token1Decimals - token0Decimals);
        uint256 intermediate = FullMath.mulDiv(inverseScale, uint256(1) << 96, sqrtPriceX96);
        return FullMath.mulDiv(intermediate, uint256(1) << 96, sqrtPriceX96);
    }

    /// @notice Unsigned absolute value of a signed WAD amount.
    function abs(int256 value) internal pure returns (uint256) {
        return value < 0 ? uint256(-value) : uint256(value);
    }
}
