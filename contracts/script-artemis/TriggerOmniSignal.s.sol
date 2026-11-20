// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";

interface IPoolSwap {
    struct Params {
        bool zeroForOne;
        int256 amountSpecified;
        uint160 sqrtPriceLimitX96;
    }

    struct TestSettings {
        bool takeClaims;
        bool settleUsingBurn;
    }

    function swap(PoolKey memory key, Params memory params, TestSettings memory settings, bytes memory hookData)
        external
        payable
        returns (int256 delta);
}

/// @notice Emit a fresh hedge signal from the armed v4 pool so the live Omni
/// relay can pick it up after a redeploy. Does not change epoch state.
contract TriggerOmniSignalScript is Script {
    address private constant POOL_SWAP = 0x9140a78c1A137c7fF1c151EC8231272aF78a99A4;
    address private constant USDC = 0xf8462DD6FE30589dAedbDb12BF7217Fdc9E3ab2A;
    address private constant VETH = 0xdcAd467D68c2FCc4726dd48570dBE1A87153B1DE;

    function run() external {
        require(block.chainid == 1301, "expected Unichain Sepolia");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);
        address hookAddr = vm.envAddress("ARTEMIS_HOOK");

        (address c0, address c1) = USDC < VETH ? (USDC, VETH) : (VETH, USDC);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(hookAddr)
        });

        bool reverse = vm.envOr("REVERSE_SWAP", false);
        vm.startBroadcast(pk);
        if (reverse) {
            IERC20(USDC).approve(POOL_SWAP, type(uint256).max);
            IPoolSwap(POOL_SWAP)
                .swap(
                    key,
                    IPoolSwap.Params({
                        zeroForOne: false,
                        amountSpecified: int256(vm.envOr("REVERSE_USDC", uint256(8_000e6))),
                        sqrtPriceLimitX96: 1_461_446_703_485_210_103_287_273_052_039_753_663
                    }),
                    IPoolSwap.TestSettings({takeClaims: false, settleUsingBurn: false}),
                    ""
                );
        } else {
            IERC20(VETH).approve(POOL_SWAP, type(uint256).max);
            IPoolSwap(POOL_SWAP)
                .swap(
                    key,
                    IPoolSwap.Params({zeroForOne: true, amountSpecified: -10e15, sqrtPriceLimitX96: 4_295_128_740}),
                    IPoolSwap.TestSettings({takeClaims: false, settleUsingBurn: false}),
                    ""
                );
        }
        vm.stopBroadcast();
        console.log("Triggered swap for hook", hookAddr);
        console.log("Sender", me);
    }
}
