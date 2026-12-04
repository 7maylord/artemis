// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";

import {ArtemisHook} from "../src/ArtemisHook.sol";
import {ArtemisVault} from "../src/ArtemisVault.sol";
import {UniPerpHedgeAdapter} from "../src/UniPerpHedgeAdapter.sol";
import {UniPerpVenue} from "../src/UniPerpVenue.sol";
import {UnderwriterVault} from "../src/UnderwriterVault.sol";
import {EpochSettlement} from "../src/EpochSettlement.sol";
import {UniPerpPriceSource} from "../src/uniperp/UniPerpPriceSource.sol";

/// @notice One-shot deployment of the Artemis contracts against the
/// Artemis-owned UniPerp venue on Unichain Sepolia. All wiring setters are
/// one-time owner calls, so there is no cyclic-constructor problem.
contract DeployArtemisScript is Script {
    address private constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    address private constant V4_POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address private constant V4_STATE_VIEW = 0xc199F1072a74D4e905ABa1A84d9a45E2546B6222;

    address internal usdc;
    address internal veth;
    address internal router;
    address internal pm;
    address internal margin;
    address internal oracle;
    address internal hookAddr;
    bytes32 internal poolId;
    address internal deployer;

    UniPerpVenue internal venue;
    UniPerpHedgeAdapter internal adapter;
    ArtemisHook internal hook;
    ArtemisVault internal vault;
    UnderwriterVault internal underwriter;
    UniPerpPriceSource internal priceSource;
    EpochSettlement internal settlement;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(pk);
        require(block.chainid == 1301, "wrong chain: expected 1301");

        usdc = vm.envOr("UNIPERP_USDC", address(0xf8462DD6FE30589dAedbDb12BF7217Fdc9E3ab2A));
        veth = vm.envOr("UNIPERP_VETH", address(0xdcAd467D68c2FCc4726dd48570dBE1A87153B1DE));
        router = vm.envOr("UNIPERP_ROUTER", address(0xaAe00caB6cEE1FDD883E98dDc86F9B9fdf1483d9));
        pm = vm.envOr("UNIPERP_PM", address(0xB58B8A58bc1Eb4C7fa1A2F50E49d363fE6014d8e));
        margin = vm.envOr("UNIPERP_MARGIN", address(0x2C7DeD967744fE02865a464EAA708e57b460af50));
        oracle = vm.envOr("UNIPERP_ORACLE", address(0x0Ba755f3376aAc709b5DAeDF997019F69F5D2c9E));
        poolId =
            vm.envOr("UNIPERP_POOL_ID", bytes32(0xe3c55e0cb8d14c08bf34b288ded631d8d6e31a5e9c36cc2c66b05976281c2bae));

        vm.startBroadcast(pk);
        _deployCore();
        _deployHook();
        _deployStrategy();
        _wire();
        vm.stopBroadcast();
        _report();
    }

    function _deployCore() internal {
        (address c0, address c1) = usdc < veth ? (usdc, veth) : (veth, usdc);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(vm.envOr("UNIPERP_HOOK", address(0xDB240e39516A7Dc24C8eB78014cbd7B2c8f89aC8)))
        });
        venue = new UniPerpVenue(usdc, router, pm, margin, oracle, deployer, deployer, key, 1e18);
        adapter = new UniPerpHedgeAdapter(usdc, address(venue), uint256(poolId), deployer, deployer, deployer);
    }

    function _deployHook() internal {
        bytes memory args = abi.encode(V4_POOL_MANAGER, V4_STATE_VIEW, deployer, deployer);
        // Salt/address mined off-chain via `cast create2` to avoid an EVM memory
        // limit in the in-contract HookMiner search on large deploy scripts.
        bytes32 salt = vm.envOr("HOOK_SALT", bytes32(0));
        address mined = vm.envOr("HOOK_EXPECTED", address(0));
        require(salt != bytes32(0) && mined != address(0), "provide HOOK_SALT and HOOK_EXPECTED");
        require(uint160(mined) & Hooks.ALL_HOOK_MASK == uint160(Hooks.AFTER_SWAP_FLAG), "bad hook flags");
        bytes memory initCode = abi.encodePacked(type(ArtemisHook).creationCode, args);
        (bool ok, bytes memory ret) = CREATE2_DEPLOYER.call(abi.encodePacked(salt, initCode));
        require(ok, "CREATE2 hook deploy failed");
        require(address(bytes20(ret)) == mined, "hook address mismatch");
        hookAddr = mined;
        hook = ArtemisHook(mined);
    }

    function _deployStrategy() internal {
        underwriter = new UnderwriterVault(usdc, deployer);
        priceSource = new UniPerpPriceSource(
            oracle, poolId, vm.envOr("CHAINLINK_ETH_USD", address(0xd9c93081210dFc33326B2af4C2c11848095E6a9a))
        );
        vault = new ArtemisVault(usdc, address(adapter), hookAddr, deployer);
        settlement = new EpochSettlement(
            address(vault), address(adapter), address(underwriter), address(priceSource), deployer, 0
        );
    }

    function _wire() internal {
        venue.setController(address(adapter));
        adapter.setVault(address(vault));
        adapter.setSettlement(address(settlement));
        hook.setController(address(vault));
        underwriter.setSettlement(address(settlement));
        vault.setController(address(settlement));
    }

    function _report() internal view {
        console.log("UniPerpVenue", address(venue));
        console.log("UniPerpHedgeAdapter", address(adapter));
        console.log("ArtemisHook", hookAddr);
        console.log("ArtemisVault", address(vault));
        console.log("UnderwriterVault", address(underwriter));
        console.log("UniPerpPriceSource", address(priceSource));
        console.log("EpochSettlement", address(settlement));
        console.log("PoolId", vm.toString(poolId));
        console.log("Deployer", deployer);
    }
}
