// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {ArtemisCallback} from "../src-reactive/ArtemisCallback.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {IHedgeRequestSink} from "../src-reactive/interfaces/IOmniDependencies.sol";

interface IMigrationAdmin {
    function setController(address) external;
    function setHookAcknowledger(address) external;
    function requestOutstanding() external view returns (bool);
}

interface IForkSwap {
    struct Key {
        address currency0;
        address currency1;
        uint24 fee;
        int24 tickSpacing;
        address hooks;
    }

    struct Params {
        bool zeroForOne;
        int256 amountSpecified;
        uint160 sqrtPriceLimitX96;
    }

    struct Settings {
        bool takeClaims;
        bool settleUsingBurn;
    }
    function swap(Key calldata, Params calldata, Settings calldata, bytes calldata) external payable returns (int256);
}

/// Fork simulation only: impersonates administrators/proxy; never broadcasts.
contract LiveMigrationForkTest is Test {
    address constant OWNER = 0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d;
    address constant PROXY = 0x775c9B990ADe401060B78D0e98684eEf8d2466C1;
    address constant RELAY = 0xa451F452055351dE4745619414FDA08f1175C3a6;
    address constant HOOK = 0x1d6EB0C54358823baDBaD71A4F6cA840F1B50040;
    address constant ADAPTER = 0xbA48e32c771590143d9E46E86a92e3396b2f2C61;
    address constant VAULT = 0x3867317b236d8162Eaf5f731208f544549B20920;

    function test_migrateConfirmedRequestThenRealPoolSwap() public {
        if (!vm.envOr("RUN_MIGRATION_FORK_TEST", false)) vm.skip(true);
        uint256 forkBlock = vm.envOr("MIGRATION_FORK_BLOCK", uint256(69052319));
        vm.createSelectFork(vm.envOr("UNICHAIN_SEPOLIA_RPC_URL", string("https://sepolia.unichain.org")), forkBlock);
        ArtemisCallback previous = ArtemisCallback(payable(0xFddB2d471afC3a7DEE05A50c2D72F0Fe9b93DA92));
        ArtemisCallback candidate = new ArtemisCallback(
            IPayable(payable(PROXY)),
            RELAY,
            ADAPTER,
            address(previous.epochDeadline()),
            HOOK,
            address(previous.executionPriceSource())
        );
        int256 exposure = IHedgeRequestSink(ADAPTER).confirmedExposureWad();
        assertLt(exposure, 0);
        assertTrue(IMigrationAdmin(HOOK).requestOutstanding());
        // Revoke old callback's write roles before importing frozen correlation.
        vm.prank(OWNER);
        IMigrationAdmin(ADAPTER).setController(address(candidate));
        vm.prank(OWNER);
        IMigrationAdmin(VAULT).setHookAcknowledger(address(candidate));
        candidate.importRequest(previous, 1);
        vm.prank(PROXY);
        candidate.settleHedge(RELAY, 1, 1, false, uint64(block.timestamp));
        assertFalse(IMigrationAdmin(HOOK).requestOutstanding());
        assertEq(IHedgeRequestSink(ADAPTER).confirmedExposureWad(), exposure);
        vm.recordLogs();
        vm.prank(OWNER);
        IForkSwap(0x9140a78c1A137c7fF1c151EC8231272aF78a99A4)
            .swap(
                IForkSwap.Key(
                    0x147BdC1d58f5FF4E48Dd3B178bDc3A7223Fe573b,
                    0xFc5699215c669d859B7BCF384e10adf8A17081dE,
                    3000,
                    60,
                    HOOK
                ),
                IForkSwap.Params(true, -4e15, 3500000000000000000000000),
                IForkSwap.Settings(false, false),
                ""
            );
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool signaled;
        for (uint256 i; i < logs.length; ++i) {
            if (
                logs[i].emitter != HOOK
                    || logs[i].topics[0]
                        != keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64,bool,uint256)")
            ) continue;
            signaled = true;
            assertGt(uint256(logs[i].topics[2]), previous.signalByRequest(1));
        }
        assertTrue(signaled, "real PoolManager swap must emit next signal");
        assertTrue(IMigrationAdmin(HOOK).requestOutstanding());
        // Duplicate old settlement must not clear the new signal.
        vm.prank(PROXY);
        candidate.settleHedge(RELAY, 1, 1, false, uint64(block.timestamp));
        assertTrue(IMigrationAdmin(HOOK).requestOutstanding());
    }
}
