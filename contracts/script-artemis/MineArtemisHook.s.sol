// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-hooks-public/src/utils/HookMiner.sol";
import {ArtemisHook} from "../src/ArtemisHook.sol";

/// @notice Calculates the deterministic Artemis hook deployment parameters.
/// @dev This script does not broadcast or change chain state.
contract MineArtemisHookScript is Script {
    address private constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    address private constant V4_POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address private constant V4_STATE_VIEW = 0xc199F1072a74D4e905ABa1A84d9a45E2546B6222;

    function run() external view {
        address deployer = vm.addr(vm.envUint("PRIVATE_KEY"));
        bytes memory constructorArgs = abi.encode(V4_POOL_MANAGER, V4_STATE_VIEW, deployer, deployer);
        (address hookAddress, bytes32 salt) = HookMiner.find(
            CREATE2_DEPLOYER, uint160(Hooks.AFTER_SWAP_FLAG), type(ArtemisHook).creationCode, constructorArgs
        );
        console.log("HOOK_EXPECTED", hookAddress);
        console.log("HOOK_SALT");
        console.logBytes32(salt);
    }
}
