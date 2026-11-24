// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ArtemisReactive} from "../src-reactive/ArtemisReactive.sol";
import {ArtemisCallback} from "../src-reactive/ArtemisCallback.sol";
import {
    MockSink,
    MockEpochDeadline,
    MockHookAck,
    MockProxy,
    MockSystemContract,
    MockExecutionPriceSource
} from "./ArtemisCallback.t.sol";

contract ArtemisReactiveTest is Test {
    address private constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 private constant ORIGIN_CHAIN = 1301;
    uint256 private constant DEST_CHAIN = 1301;
    address private constant HOOK_ADDR = address(0x1234);
    uint256 private constant CRON100_TOPIC = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint64 private constant SIGNAL_ID = 42;

    MockSystemContract internal system;
    MockProxy internal proxy;
    MockSink internal sink;
    MockEpochDeadline internal epochs;
    MockHookAck internal hookAck;
    MockExecutionPriceSource internal executionPrice;
    ArtemisReactive internal reactive;
    ArtemisCallback internal callback;

    uint256 internal nonce;
    uint256 internal hedgeTopic;
    uint256 internal confirmedTopic;

    function setUp() public {
        vm.warp(1_000_000);
        MockSystemContract impl = new MockSystemContract();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        system = MockSystemContract(payable(SYSTEM_ADDR));

        proxy = new MockProxy();
        sink = new MockSink();
        epochs = new MockEpochDeadline();
        hookAck = new MockHookAck();
        executionPrice = new MockExecutionPriceSource();
        executionPrice.set(2_000e18, uint64(block.timestamp));

        reactive = new ArtemisReactive(ORIGIN_CHAIN, HOOK_ADDR, address(sink), DEST_CHAIN, 1);
        callback = new ArtemisCallback(
            IPayable(payable(address(proxy))),
            address(reactive),
            address(sink),
            address(epochs),
            address(hookAck),
            address(executionPrice)
        );
        reactive.setCallbackRecipient(address(callback));

        hedgeTopic =
            uint256(keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64,bool,uint256)"));
        confirmedTopic = uint256(keccak256("ExposureConfirmed(uint64,int256)"));
    }

    function _log(
        uint256 chainId_,
        address contract_,
        uint256 topic0_,
        uint256 topic1_,
        uint256 topic2_,
        uint256 opCode_,
        bytes memory data_
    ) internal returns (IReactive.LogRecord memory) {
        ++nonce;
        return IReactive.LogRecord({
            chainId: chainId_,
            contractAddress: contract_,
            topic0: topic0_,
            topic1: topic1_,
            topic2: topic2_,
            topic3: 0,
            data: data_,
            blockNumber: block.number,
            opCode: opCode_,
            blockHash: uint256(keccak256(abi.encode("block", nonce))),
            txHash: uint256(keccak256(abi.encode("tx", nonce))),
            logIndex: nonce
        });
    }

    function _signalLog(uint64 epochId_, uint64 signalId_, uint64 observationTime_)
        internal
        returns (IReactive.LogRecord memory)
    {
        bytes memory data = abi.encode(
            int256(-2e18), uint256(1e18), uint256(2000e18), uint160(0), observationTime_, false, uint256(1e18)
        );
        return _log(ORIGIN_CHAIN, HOOK_ADDR, hedgeTopic, epochId_, signalId_, 3, data);
    }

    function _deliver(uint256 index) internal {
        (,,, bytes memory payload) = system.callbacks(index);
        proxy.deliver(address(reactive), address(callback), payload);
    }

    function test_signalRelayEndToEnd() public {
        vm.prank(SYSTEM_ADDR);
        reactive.react(_signalLog(1, SIGNAL_ID, uint64(block.timestamp)));
        assertEq(system.count(), 1, "one callback requested");
        _deliver(0);
        assertEq(sink.lastTarget(), -2e18, "destination adapter received the target");
        assertEq(callback.executedSignal(SIGNAL_ID), true);
    }

    function test_onlySystemCanReact() public {
        vm.expectRevert();
        vm.prank(address(0xBAD));
        reactive.react(_signalLog(1, SIGNAL_ID, uint64(block.timestamp)));
    }

    function test_wrongChainAndWrongContractAreIgnored() public {
        IReactive.LogRecord memory wrongChain = _signalLog(1, SIGNAL_ID, uint64(block.timestamp));
        wrongChain.chainId = 999;
        vm.prank(SYSTEM_ADDR);
        reactive.react(wrongChain);

        IReactive.LogRecord memory wrongContract = _signalLog(1, SIGNAL_ID + 1, uint64(block.timestamp));
        wrongContract.contractAddress = address(0xDEAD);
        vm.prank(SYSTEM_ADDR);
        reactive.react(wrongContract);

        assertEq(system.count(), 0, "no forged origin produced a callback");
    }

    function test_wrongEpochAndDuplicateSignalAreIgnored() public {
        vm.prank(SYSTEM_ADDR);
        reactive.react(_signalLog(2, SIGNAL_ID, uint64(block.timestamp))); // future epoch
        assertEq(system.count(), 0);

        vm.prank(SYSTEM_ADDR);
        reactive.react(_signalLog(1, SIGNAL_ID, uint64(block.timestamp)));
        vm.prank(SYSTEM_ADDR);
        reactive.react(_signalLog(1, SIGNAL_ID, uint64(block.timestamp))); // duplicate signal id
        assertEq(system.count(), 1);
    }

    function test_staleObservationIsIgnored() public {
        vm.prank(SYSTEM_ADDR);
        reactive.react(_signalLog(1, SIGNAL_ID, uint64(block.timestamp - 86_401)));
        assertEq(system.count(), 0);
    }

    function test_settlementRelayFulfillsAndAcknowledges() public {
        vm.prank(SYSTEM_ADDR);
        reactive.react(_signalLog(1, SIGNAL_ID, uint64(block.timestamp)));
        _deliver(0);
        uint64 requestId = sink.lastRequestId();

        bytes memory data = abi.encode(int256(-2e18));
        IReactive.LogRecord memory settled = _log(ORIGIN_CHAIN, address(sink), confirmedTopic, requestId, 0, 2, data);
        vm.prank(SYSTEM_ADDR);
        reactive.react(settled);
        assertEq(system.count(), 2);
        _deliver(1);
        assertEq(sink.fulfilledId(), requestId);
        assertEq(hookAck.lastAcked(), SIGNAL_ID, "hook latch released after settlement");
    }

    function test_cronRequestsScheduledReconciliation() public {
        bytes memory data = abi.encode(uint256(block.number));
        IReactive.LogRecord memory cron = _log(
            block.chainid, address(uint160(0x0000000000000000000000000000000000fffFfF)), CRON100_TOPIC, 0, 0, 1, data
        );
        vm.prank(SYSTEM_ADDR);
        reactive.react(cron);
        assertEq(system.count(), 1);
        _deliver(0);
        assertEq(sink.reconciles(), 1, "scheduled check reconciled venue exposure");
    }

    function test_ownerConfigurationAndDebt() public {
        reactive.setCurrentEpoch(2);
        assertEq(reactive.currentEpoch(), 2);
        reactive.setCronEnabled(false);
        assertFalse(reactive.cronEnabled());
        reactive.setCronEnabled(true);
        assertTrue(reactive.cronEnabled());
        reactive.coverDebt();
        vm.prank(address(0xBAD));
        vm.expectRevert(ArtemisReactive.Unauthorized.selector);
        reactive.setCurrentEpoch(3);
    }

    function test_noRecipientAndBadShapeAreSkipped() public {
        reactive.setCallbackRecipient(address(0));
        IReactive.LogRecord memory sig = _signalLog(1, 9, uint64(block.timestamp));
        vm.prank(SYSTEM_ADDR);
        reactive.react(sig);
        reactive.setCallbackRecipient(0x8c83e6eda160d5d283D614636c6AcB84ff3553A2);

        IReactive.LogRecord memory badShape = _signalLog(1, 10, uint64(block.timestamp));
        badShape.opCode = 2;
        vm.prank(SYSTEM_ADDR);
        reactive.react(badShape);
        assertEq(_callbackCount(), 0);
    }

    function test_duplicateSettlementAndBadShapeAreSkipped() public {
        IReactive.LogRecord memory settled = _log(
            1301,
            address(sink),
            uint256(keccak256("ExposureConfirmed(uint64,int256)")),
            7,
            0,
            2,
            abi.encode(int256(-1e18))
        );
        vm.prank(SYSTEM_ADDR);
        reactive.react(settled);
        uint256 afterFirst = _callbackCount();
        vm.prank(SYSTEM_ADDR);
        reactive.react(settled);
        assertEq(_callbackCount(), afterFirst, "duplicate settlement skipped");

        IReactive.LogRecord memory bad = settled;
        bad.opCode = 1;
        vm.prank(SYSTEM_ADDR);
        reactive.react(bad);

        reactive.setCallbackRecipient(address(0));
        vm.prank(SYSTEM_ADDR);
        reactive.react(
            _log(
                1301,
                address(sink),
                uint256(keccak256("ExposureRequestExpired(uint64,int256)")),
                8,
                0,
                2,
                abi.encode(int256(0))
            )
        );
    }

    function test_cronDisabledSkips() public {
        reactive.setCronEnabled(false);
        IReactive.LogRecord memory cron = _log(
            block.chainid,
            address(uint160(0x0000000000000000000000000000000000fffFfF)),
            0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70,
            0,
            0,
            1,
            abi.encode(uint256(block.number))
        );
        uint256 before = _callbackCount();
        vm.prank(SYSTEM_ADDR);
        reactive.react(cron);
        assertEq(_callbackCount(), before);
    }

    function _callbackCount() internal view returns (uint256) {
        return system.count();
    }

    function test_unmatchedAndExpiredSettlementAreHandled() public {
        vm.prank(SYSTEM_ADDR);
        reactive.react(_log(1301, address(0xBEEF), 0x1234, 0, 0, 1, ""));

        IReactive.LogRecord memory expired = _log(
            1301,
            address(sink),
            uint256(keccak256("ExposureRequestExpired(uint64,int256)")),
            77,
            0,
            2,
            abi.encode(int256(0))
        );
        vm.prank(SYSTEM_ADDR);
        reactive.react(expired);
        assertEq(system.count(), 1);
    }

    function test_cronWithNoRecipientIsSkipped() public {
        reactive.setCallbackRecipient(address(0));
        IReactive.LogRecord memory cron = _log(
            block.chainid,
            address(uint160(0x0000000000000000000000000000000000fffFfF)),
            0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70,
            0,
            0,
            1,
            abi.encode(uint256(block.number))
        );
        uint256 before = system.count();
        vm.prank(SYSTEM_ADDR);
        reactive.react(cron);
        assertEq(system.count(), before);
    }

    function test_legacySignalSignatureIsRelayed() public {
        uint256 legacyTopic = uint256(keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64)"));
        IReactive.LogRecord memory legacy = _log(
            ORIGIN_CHAIN,
            HOOK_ADDR,
            legacyTopic,
            1,
            99,
            3,
            abi.encode(int256(-1e18), uint256(2e18), uint256(2000e18), uint160(0), uint64(block.timestamp))
        );
        uint256 before = system.count();
        vm.prank(SYSTEM_ADDR);
        reactive.react(legacy);
        assertEq(system.count(), before + 1, "legacy hook event must relay");
    }

    function test_legacySignalGuards() public {
        uint256 legacyTopic = uint256(keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64)"));
        IReactive.LogRecord memory bad = _log(
            ORIGIN_CHAIN,
            HOOK_ADDR,
            legacyTopic,
            1,
            100,
            2,
            abi.encode(int256(-1e18), uint256(2e18), uint256(2000e18), uint160(0), uint64(block.timestamp))
        );
        vm.prank(SYSTEM_ADDR);
        reactive.react(bad);

        IReactive.LogRecord memory wrongEpoch = bad;
        wrongEpoch.topic1 = 2;
        wrongEpoch.opCode = 3;
        vm.prank(SYSTEM_ADDR);
        reactive.react(wrongEpoch);
        assertEq(system.count(), 0);
    }

    function test_resubscribeSignalTopics() public {
        reactive.subscribeSignalTopics();
        vm.prank(address(0xBAD));
        vm.expectRevert("owner");
        reactive.subscribeSignalTopics();
    }
}
