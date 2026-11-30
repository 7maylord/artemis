// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ArtemisHookTest} from "./ArtemisHook.t.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockHedgeVenue} from "../src/mocks/MockHedgeVenue.sol";
import {UniPerpHedgeAdapter} from "../src/UniPerpHedgeAdapter.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Vm} from "forge-std/Vm.sol";

interface IRelayHarness {
    struct LogRecord {
        uint256 chainId;
        address contractAddress;
        uint256 topic0;
        uint256 topic1;
        uint256 topic2;
        uint256 topic3;
        bytes data;
        uint256 blockNumber;
        uint256 opCode;
        uint256 blockHash;
        uint256 txHash;
        uint256 logIndex;
    }
    function react(LogRecord calldata) external;
    function setCallbackRecipient(address) external;
}

interface ISystemHarness {
    function count() external view returns (uint256);
    function callbacks(uint256) external view returns (uint256, address, uint64, bytes memory);
}

interface IProxyHarness {
    function deliver(address, address, bytes calldata) external;
}

interface ICallbackHarness {
    function executeHedge(
        address,
        uint64,
        uint64,
        int256,
        uint256,
        uint256,
        uint256,
        uint64,
        uint64,
        uint64,
        bool,
        uint256
    ) external;
    function scheduledCheck(address, uint64, uint64) external;
    function settleHedge(address, uint64, uint64, bool, uint64) external;
    function settledRequest(uint64) external view returns (bool);
}

interface IPriceSetup {
    function set(uint256, uint64) external;
}

/// Real hook logic, adapter and compiled callback; venue/oracle and transport
/// are local doubles. This does not replace a PoolManager/Reactive transport test.
contract CallbackHookIntegrationTest is ArtemisHookTest {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;

    function _relayEvent(address relay, address emitter, bytes32 topic, uint256 nonce) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != emitter || logs[i].topics[0] != topic) continue;
            IRelayHarness.LogRecord memory record;
            record.chainId = 1301;
            record.contractAddress = emitter;
            record.topic0 = uint256(logs[i].topics[0]);
            record.topic1 = logs[i].topics.length > 1 ? uint256(logs[i].topics[1]) : 0;
            record.topic2 = logs[i].topics.length > 2 ? uint256(logs[i].topics[2]) : 0;
            record.data = logs[i].data;
            record.opCode = logs[i].topics.length;
            record.blockNumber = block.number;
            record.txHash = nonce;
            record.logIndex = i;
            vm.prank(SYSTEM);
            IRelayHarness(relay).react(record);
            found = true;
        }
        assertTrue(found, "expected source event absent");
    }

    function _deliver(address relay, address proxy, uint256 index) internal {
        (, address recipient,, bytes memory payload) = ISystemHarness(SYSTEM).callbacks(index);
        IProxyHarness(proxy).deliver(relay, recipient, payload);
    }

    function test_hookAdapterCallbackAutomaticConfirmationAndAck() public {
        vm.warp(1000000);
        MockERC20 asset = new MockERC20("USD", "USD", 6, 0);
        MockHedgeVenue venue = new MockHedgeVenue(address(asset));
        venue.setPrice(2000e18);
        venue.setAutomaticMargin(true);
        UniPerpHedgeAdapter adapter =
            new UniPerpHedgeAdapter(address(asset), address(venue), 1, address(this), address(this), address(this));
        asset.mint(address(this), 20000e6);
        asset.approve(address(adapter), 20000e6);
        adapter.depositCollateral(20000e6);
        address epochs = deployCode("out-reactive/ArtemisCallback.t.sol/MockEpochDeadline.json");
        address price = deployCode("out-reactive/ArtemisCallback.t.sol/MockExecutionPriceSource.json");
        IPriceSetup(price).set(2000e18, uint64(block.timestamp));
        address proxy = deployCode("out-reactive/ArtemisCallback.t.sol/MockProxy.json");
        address systemImpl = deployCode("out-reactive/ArtemisCallback.t.sol/MockSystemContract.json");
        vm.etch(SYSTEM, systemImpl.code);
        address relay = deployCode(
            "out-reactive/ArtemisReactive.sol/ArtemisReactive.json",
            abi.encode(uint256(1301), address(hook), address(adapter), uint256(1301), uint64(1))
        );
        ICallbackHarness callback = ICallbackHarness(
            deployCode(
                "out-reactive/ArtemisCallback.sol/ArtemisCallback.json",
                abi.encode(proxy, relay, address(adapter), epochs, address(hook), price)
            )
        );
        adapter.setController(address(callback));
        IRelayHarness(relay).setCallbackRecipient(address(callback));
        vm.prank(controller);
        hook.setAcknowledger(address(callback));
        _arm();
        vm.recordLogs();
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertTrue(hook.requestOutstanding());
        _relayEvent(
            relay,
            address(hook),
            keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64,bool,uint256)"),
            1
        );
        assertEq(ISystemHarness(SYSTEM).count(), 1);
        _deliver(relay, proxy, 0);
        assertEq(adapter.pendingRequestId(), 1);
        vm.recordLogs();
        vm.prank(proxy);
        callback.scheduledCheck(relay, 2, uint64(block.timestamp));
        assertEq(adapter.pendingRequestId(), 0);
        assertTrue(hook.requestOutstanding(), "confirmation is not acknowledgement");
        _relayEvent(relay, address(adapter), keccak256("ExposureConfirmed(uint64,int256)"), 2);
        assertEq(ISystemHarness(SYSTEM).count(), 2);
        _deliver(relay, proxy, 1);
        assertEq(adapter.confirmedExposureWad(), adapter.aggregateVenueExposureWad());
        assertFalse(hook.requestOutstanding());
        vm.prank(proxy);
        callback.settleHedge(relay, 1, 3, false, uint64(block.timestamp));
        assertFalse(hook.requestOutstanding());
    }

    function test_staleSettlementCannotClearNewerSignal() public {
        vm.warp(1000000);
        MockERC20 asset = new MockERC20("USD", "USD", 6, 0);
        MockHedgeVenue venue = new MockHedgeVenue(address(asset));
        venue.setPrice(2000e18);
        venue.setAutomaticMargin(true);
        UniPerpHedgeAdapter adapter =
            new UniPerpHedgeAdapter(address(asset), address(venue), 1, address(this), address(this), address(this));
        asset.mint(address(this), 20000e6);
        asset.approve(address(adapter), 20000e6);
        adapter.depositCollateral(20000e6);
        address epochs = deployCode("out-reactive/ArtemisCallback.t.sol/MockEpochDeadline.json");
        address price = deployCode("out-reactive/ArtemisCallback.t.sol/MockExecutionPriceSource.json");
        IPriceSetup(price).set(2000e18, uint64(block.timestamp));
        address proxy = deployCode("out-reactive/ArtemisCallback.t.sol/MockProxy.json");
        address systemImpl = deployCode("out-reactive/ArtemisCallback.t.sol/MockSystemContract.json");
        vm.etch(SYSTEM, systemImpl.code);
        address relay = deployCode(
            "out-reactive/ArtemisReactive.sol/ArtemisReactive.json",
            abi.encode(uint256(1301), address(hook), address(adapter), uint256(1301), uint64(1))
        );
        ICallbackHarness callback = ICallbackHarness(
            deployCode(
                "out-reactive/ArtemisCallback.sol/ArtemisCallback.json",
                abi.encode(proxy, relay, address(adapter), epochs, address(hook), price)
            )
        );
        adapter.setController(address(callback));
        IRelayHarness(relay).setCallbackRecipient(address(callback));
        vm.prank(controller);
        hook.setAcknowledger(address(callback));
        hook.setParams(6_500, 0, 10_000, 0);
        _arm();

        vm.recordLogs();
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        _relayEvent(
            relay,
            address(hook),
            keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64,bool,uint256)"),
            1
        );
        _deliver(relay, proxy, 0);
        vm.prank(proxy);
        callback.scheduledCheck(relay, 2, uint64(block.timestamp));
        vm.recordLogs();
        vm.prank(proxy);
        callback.settleHedge(relay, 1, 3, false, uint64(block.timestamp));
        assertFalse(hook.requestOutstanding(), "first signal settled");

        // A fresh signal opens a newer latch; a replay of settlement 1 cannot clear it.
        vm.warp(block.timestamp + 301);
        hook.trigger(key, SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}), "");
        assertTrue(hook.requestOutstanding());
        vm.prank(proxy);
        callback.settleHedge(relay, 1, 4, false, uint64(block.timestamp));
        assertTrue(hook.requestOutstanding(), "stale settlement must not clear newer latch");
        assertEq(hook.nextRequestId(), 3, "stale settlement must not create a new signal");
    }
}
