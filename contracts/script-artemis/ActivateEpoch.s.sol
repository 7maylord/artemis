// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {ManagedPosition} from "../src/types/ArtemisTypes.sol";

interface IVault2 {
    function enroll(uint256) external;
    function stageActivation(uint256, uint256, uint256, uint64, bytes32, ManagedPosition calldata, uint256) external;
    function executeActivation() external;
}

interface ISettle2 {
    function arm(uint64, uint256, uint256, uint16, uint16, uint256, bytes32) external;
    function activate(uint64) external;
}

/// Epoch activation on the live stack: `EPOCH=<n> forge script ... --broadcast --slow`. Liquidity is 2x
/// epoch 1 so the first hedge clears the venue's 100 USDC minMargin (see test/Epoch2Activation.fork.t.sol).
contract ActivateEpochScript is Script {
    address constant VAULT = 0x3867317b236d8162Eaf5f731208f544549B20920;
    address constant SETTLEMENT = 0x4e2dE1ff6e485e9141BCe0cCF50a3CA1e355b437;
    address constant USDC = 0xFc5699215c669d859B7BCF384e10adf8A17081dE;
    bytes32 constant POOL_ID = 0x0f0287670fd2a914aaeebb8351a6219ec3aef997a3794be76e9d64ca3a6c5098;

    function run() external {
        require(block.chainid == 1301, "expected Unichain Sepolia");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);
        require(me == 0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d, "use deployment key");
        uint64 epoch = uint64(vm.envUint("EPOCH"));
        bytes32 terms = keccak256(abi.encodePacked("artemis-epoch-", vm.toString(epoch)));

        vm.startBroadcast(pk);
        (bool ok,) = USDC.call(abi.encodeWithSignature("mint(address,uint256)", me, 10_000e6));
        require(ok, "mint");
        (ok,) = USDC.call(abi.encodeWithSignature("approve(address,uint256)", VAULT, type(uint256).max));
        require(ok, "approve");
        IVault2(VAULT).enroll(10_000e6);
        ISettle2(SETTLEMENT).arm(epoch, 10_000e6, 2_000e18, 3_500, 500, 25e6, terms);
        ManagedPosition memory p = ManagedPosition({
            poolId: POOL_ID,
            tickLower: -200_940,
            tickUpper: -199_740,
            liquidity: 317_683_068_783_804,
            token0IsEth: true,
            token0Decimals: 18,
            token1Decimals: 6
        });
        IVault2(VAULT).stageActivation(9_000e6, 1_000e6, 2_000e18, 3600, terms, p, 6_500);
        IVault2(VAULT).executeActivation();
        ISettle2(SETTLEMENT).activate(epoch);
        vm.stopBroadcast();
        console.log("epoch activated", epoch);
    }
}
