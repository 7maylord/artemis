// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ManagedPosition} from "../src/types/ArtemisTypes.sol";
import {ArtemisVault} from "../src/ArtemisVault.sol";
import {EpochSettlement} from "../src/EpochSettlement.sol";
import {UnderwriterVault} from "../src/UnderwriterVault.sol";

interface IPoolManagerLite {
    function initialize(PoolKey memory key, uint160 sqrtPriceX96) external returns (int24 tick);
}

interface IPoolModifyLiquidity {
    struct Params {
        int24 tickLower;
        int24 tickUpper;
        int256 liquidityDelta;
        bytes32 salt;
    }

    function modifyLiquidity(PoolKey memory key, Params memory params, bytes memory hookData)
        external
        payable
        returns (int256 delta);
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

    function swap(PoolKey memory key, Params memory params, TestSettings memory settings, bytes memory hookData)
        external
        payable
        returns (int256 delta);
}

/// @notice Arm epoch 1 on a real v4 pool using ArtemisHook, then execute a swap
/// so the hook emits HedgeTargetSet and the live Omni relay can pick it up.
contract ActivateOmniDemoScript is Script {
    using PoolIdLibrary for PoolKey;

    address private constant POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address private constant POOL_MODIFY = 0x5fa728C0A5cfd51BEe4B060773f50554c0C8A7AB;
    address private constant POOL_SWAP = 0x9140a78c1A137c7fF1c151EC8231272aF78a99A4;

    address internal usdcAddr;
    address internal vethAddr;
    address internal hookAddr; // 0x7557cB314273c21d10861743B26648f284744040;
    address internal vaultAddr;
    address internal adapterAddr;
    address internal underwriterAddr;
    address internal settlementAddr;

    address internal me;
    uint160 private constant START_SQRT_PRICE = 3_543_191_142_285_914_205_922_034;
    int24 private constant TICK_LOWER = -200_940;
    int24 private constant TICK_UPPER = -199_740;
    int256 private constant LIQUIDITY = 158_841_534_391_902;

    function run() external {
        require(block.chainid == 1301, "expected Unichain Sepolia");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        me = vm.addr(pk);
        usdcAddr = vm.envOr("UNIPERP_USDC", address(0xf8462DD6FE30589dAedbDb12BF7217Fdc9E3ab2A));
        vethAddr = vm.envOr("UNIPERP_VETH", address(0xdcAd467D68c2FCc4726dd48570dBE1A87153B1DE));
        hookAddr = vm.envOr("ARTEMIS_HOOK", address(0x7557cB314273c21d10861743B26648f284744040));
        vaultAddr = vm.envOr("ARTEMIS_VAULT", address(0xb2D2DD40a3f8f53bcdcccA784Fd75Bd63Ce33b79));
        adapterAddr = vm.envOr("ARTEMIS_ADAPTER", address(0x86259C19B81Dd90fd35f324D32358D3BEeaf6285));
        underwriterAddr = vm.envOr("ARTEMIS_UNDERWRITER", address(0x0962AA34f2C1EBF438ba7F14C523b14A0e98Fe29));
        settlementAddr = vm.envOr("ARTEMIS_SETTLEMENT", address(0x9383a0195F7c620d07A201328496D924bA34470e));

        require(me == 0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d, "use deployment key");

        (address c0, address c1) = usdcAddr < vethAddr ? (usdcAddr, vethAddr) : (vethAddr, usdcAddr);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(hookAddr)
        });
        PoolId poolId = key.toId();

        vm.startBroadcast(pk);
        _fundAndPool(key);
        _armEpoch(poolId);
        _swap(key);
        vm.stopBroadcast();

        console.log("PoolId", vm.toString(PoolId.unwrap(poolId)));
        console.log("Epoch", uint256(1));
        console.log("Hook", hookAddr);
    }

    function _fundAndPool(PoolKey memory key) internal {
        IERC20(usdcAddr).approve(POOL_MODIFY, type(uint256).max);
        IERC20(vethAddr).approve(POOL_MODIFY, type(uint256).max);
        // Permissionless mints: no gates on these test tokens.
        _mint(IERC20(usdcAddr), 50_000e6, me);
        _mint(IERC20(vethAddr), 10e18, me);

        IPoolManagerLite(POOL_MANAGER).initialize(key, START_SQRT_PRICE);
        IPoolModifyLiquidity(POOL_MODIFY)
            .modifyLiquidity(
                key,
                IPoolModifyLiquidity.Params({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: LIQUIDITY, salt: bytes32(0)
                }),
                ""
            );
    }

    function _mint(IERC20 token, uint256 amount, address to) internal {
        // Both OpenMock tokens expose the same permissionless mint signature.
        (bool ok,) = address(token).call(abi.encodeWithSignature("mint(address,uint256)", to, amount));
        require(ok, "mint failed");
    }

    function _armEpoch(PoolId poolId) internal {
        bytes32 terms = keccak256("artemis-epoch-1");
        IERC20(usdcAddr).approve(vaultAddr, type(uint256).max);
        IERC20(usdcAddr).approve(underwriterAddr, type(uint256).max);

        UnderwriterVault(underwriterAddr).deposit(5_000e6, me);
        ArtemisVault(vaultAddr).enroll(10_000e6);
        EpochSettlement(settlementAddr).arm(1, 10_000e6, 2_000e18, 3_500, 500, 25e6, terms);

        ManagedPosition memory position = ManagedPosition({
            poolId: PoolId.unwrap(poolId),
            tickLower: TICK_LOWER,
            tickUpper: TICK_UPPER,
            liquidity: uint128(uint256(LIQUIDITY)),
            token0IsEth: true,
            token0Decimals: 18,
            token1Decimals: 6
        });
        ArtemisVault(vaultAddr).stageActivation(9_000e6, 1_000e6, 2_000e18, 3600, terms, position, 6_500);
        ArtemisVault(vaultAddr).executeActivation();
        EpochSettlement(settlementAddr).activate(1);
    }

    function _swap(PoolKey memory key) internal {
        IERC20(vethAddr).approve(POOL_SWAP, type(uint256).max);
        IPoolSwap(POOL_SWAP)
            .swap(
                key,
                IPoolSwap.Params({zeroForOne: true, amountSpecified: -1e15, sqrtPriceLimitX96: 4_295_128_740}),
                IPoolSwap.TestSettings({takeClaims: false, settleUsingBurn: false}),
                ""
            );
    }
}
