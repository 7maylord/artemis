// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {ManagedPosition} from "../src/types/ArtemisTypes.sol";

interface IVault {
    function enroll(uint256) external;
    function stageActivation(uint256, uint256, uint256, uint64, bytes32, ManagedPosition calldata, uint256) external;
    function executeActivation() external;
}

interface ISettle {
    function arm(uint64, uint256, uint256, uint16, uint16, uint256, bytes32) external;
    function activate(uint64) external;
}

interface IHookV {
    function latestDesiredTarget() external view returns (int256);
    function lastSignaledTarget() external view returns (int256);
    function nextRequestId() external view returns (uint256);
}

interface IAdapterV {
    function requestExposure(uint64, int256, uint256, uint256, uint256, uint64) external returns (uint64);
}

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

    function swap(PoolKey memory, Params memory, TestSettings memory, bytes memory) external payable returns (int256);
}

/// Fork-only rehearsal of epoch-2 activation + first hedge request. Proves the epoch-2
/// target clears the venue's 100 USDC minMargin when the managed liquidity is doubled
/// (epoch-1 liquidity gave a ~$97 target and would revert with InsufficientMargin).
contract Epoch2ActivationForkTest is Test {
    using PoolIdLibrary for PoolKey;

    address constant OWNER = 0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d;
    address constant VAULT = 0x3867317b236d8162Eaf5f731208f544549B20920;
    address constant SETTLEMENT = 0x8a1665889D026914Ec1aA9b1E6Cf481A15446625;
    address constant HOOK = 0x1d6EB0C54358823baDBaD71A4F6cA840F1B50040;
    address constant ADAPTER = 0xbA48e32c771590143d9E46E86a92e3396b2f2C61;
    address constant CALLBACK = 0xe04a443Dff07c864254203aCdc97310Aae44ea23;
    address constant USDC = 0xFc5699215c669d859B7BCF384e10adf8A17081dE;
    address constant VETH = 0x147BdC1d58f5FF4E48Dd3B178bDc3A7223Fe573b;
    address constant POOL_SWAP = 0x9140a78c1A137c7fF1c151EC8231272aF78a99A4;
    int24 constant TICK_LOWER = -200_940;
    int24 constant TICK_UPPER = -199_740;
    uint128 constant LIQUIDITY_E2 = 317_683_068_783_804; // 2x epoch-1

    function test_epoch2_activate_and_first_hedge() public {
        if (!vm.envOr("RUN_FORK_TEST", false)) vm.skip(true);
        // pinned just before the live epoch-2 activation (first tx at block 69300647)
        vm.createSelectFork(
            vm.envOr("UNICHAIN_SEPOLIA_RPC_URL", string("https://sepolia.unichain.org")),
            vm.envOr("FORK_BLOCK", uint256(69300640))
        );

        (address c0, address c1) = USDC < VETH ? (USDC, VETH) : (VETH, USDC);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0), currency1: Currency.wrap(c1), fee: 3000, tickSpacing: 60, hooks: IHooks(HOOK)
        });
        assertEq(
            PoolId.unwrap(key.toId()),
            0x0f0287670fd2a914aaeebb8351a6219ec3aef997a3794be76e9d64ca3a6c5098,
            "managed pool id"
        );

        bytes32 terms = keccak256("artemis-epoch-2");
        vm.startPrank(OWNER);
        _mint(USDC, OWNER, 10_000e6);
        _approve(USDC, VAULT);
        IVault(VAULT).enroll(10_000e6);
        ISettle(SETTLEMENT).arm(2, 10_000e6, 2_000e18, 3_500, 500, 25e6, terms);
        ManagedPosition memory p = ManagedPosition({
            poolId: PoolId.unwrap(key.toId()),
            tickLower: TICK_LOWER,
            tickUpper: TICK_UPPER,
            liquidity: uint128(vm.envOr("E2_LIQ", uint256(LIQUIDITY_E2))),
            token0IsEth: true,
            token0Decimals: 18,
            token1Decimals: 6
        });
        IVault(VAULT).stageActivation(9_000e6, 1_000e6, 2_000e18, 3600, terms, p, 6_500);
        IVault(VAULT).executeActivation();
        ISettle(SETTLEMENT).activate(2);

        _mint(VETH, OWNER, 10e18);
        _approve(VETH, POOL_SWAP);
        IPoolSwap(POOL_SWAP)
            .swap(
                key,
                IPoolSwap.Params({zeroForOne: true, amountSpecified: -1e15, sqrtPriceLimitX96: 4_295_128_740}),
                IPoolSwap.TestSettings({takeClaims: false, settleUsingBurn: false}),
                ""
            );
        vm.stopPrank();

        int256 target = IHookV(HOOK).latestDesiredTarget();
        emit log_named_int("epoch2 target (wad)", target);
        assertLt(target, -0.0566e18, "target must exceed venue minMargin floor");

        // callback (controller) relays the hedge: the step that previously risked InsufficientMargin
        vm.prank(CALLBACK);
        IAdapterV(ADAPTER).requestExposure(2, target, 150e6, 1_766e18, 100, uint64(block.timestamp + 600));
    }

    function _mint(address t, address to, uint256 a) internal {
        (bool ok,) = t.call(abi.encodeWithSignature("mint(address,uint256)", to, a));
        require(ok, "mint");
    }

    function _approve(address t, address s) internal {
        (bool ok,) = t.call(abi.encodeWithSignature("approve(address,uint256)", s, type(uint256).max));
        require(ok, "approve");
    }
}
