// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Script, console} from "forge-std/Script.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ArtemisCallback} from "../src-reactive/ArtemisCallback.sol";

/// @notice Deploy the Unichain Sepolia callback dispatcher with the official
/// callback proxy and the Lasna reactive contract as its authorized sender.
contract DeployArtemisCallbackScript is Script {
    address private constant CALLBACK_PROXY = 0x775c9B990ADe401060B78D0e98684eEf8d2466C1;

    function run() external {
        require(block.chainid == 1301, "expected Unichain Sepolia (1301)");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address reactive = vm.envAddress("ARTEMIS_REACTIVE");
        address adapter = vm.envOr("ARTEMIS_ADAPTER", address(0xDA3f9682e436106aFEA52FA0b1FaB8158b4c45B0));
        address vault = vm.envOr("ARTEMIS_VAULT", address(0x7644Ac414287115b19139835066b128f8df7F879));
        address hook = vm.envOr("ARTEMIS_HOOK", address(0x879542616551821bE4D008eF35b63D2A1f3F4040));
        address executionPriceSource = vm.envAddress("ARTEMIS_EXECUTION_PRICE_SOURCE");
        uint256 funding = vm.envOr("CALLBACK_FUNDING_WEI", uint256(0.01 ether));

        vm.startBroadcast(pk);
        ArtemisCallback callback = new ArtemisCallback{value: funding}(
            IPayable(payable(CALLBACK_PROXY)), reactive, adapter, vault, hook, executionPriceSource
        );
        vm.stopBroadcast();

        console.log("ArtemisCallback", address(callback));
        console.log("CallbackProxy", CALLBACK_PROXY);
        console.log("CallbackSender", reactive);
        console.log("Funding", funding);
        console.log("ExecutionPriceSource", executionPriceSource);
    }
}
