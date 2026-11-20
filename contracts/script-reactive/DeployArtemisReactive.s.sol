// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Script, console} from "forge-std/Script.sol";
import {ArtemisReactive} from "../src-reactive/ArtemisReactive.sol";

/// @notice Deploy the Lasna-side reactive contract. The constructor subscribes
/// to hook target events, adapter settlement events and Cron100, and funds the
/// contract with lREACT for reactive transaction gas.
contract DeployArtemisReactiveScript is Script {
    function run() external {
        require(block.chainid == 5318007, "expected Reactive Lasna (5318007)");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address hook = vm.envOr("ARTEMIS_HOOK", address(0x879542616551821bE4D008eF35b63D2A1f3F4040));
        address adapter = vm.envOr("ARTEMIS_ADAPTER", address(0xDA3f9682e436106aFEA52FA0b1FaB8158b4c45B0));
        uint256 funding = vm.envOr("REACTIVE_FUNDING_WEI", uint256(1 ether));

        vm.startBroadcast(pk);
        ArtemisReactive reactive = new ArtemisReactive{value: funding}(1301, hook, adapter, 1301, 1);
        vm.stopBroadcast();

        console.log("ArtemisReactive", address(reactive));
        console.log("Owner", vm.addr(pk));
        console.log("Funding", funding);
    }
}
