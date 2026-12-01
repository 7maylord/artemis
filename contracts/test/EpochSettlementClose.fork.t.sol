// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";

interface IAdapter {
    function emergencyCloseAll(uint256) external;
    function reconcile() external;
    function confirmedExposureWad() external view returns (int256);
    function aggregateVenueSizeWad() external view returns (uint256);
    function pendingRequestId() external view returns (uint64);
    function setPaused(bool) external;
}

interface ISettlement {
    function beginClose(uint64) external;
    function reconcilePending() external;
    function unwind() external;
    function confirmUnwind() external;
    function recordValue(uint256) external;
    function finalize() external;
    function currentEpoch() external view returns (uint64);
}

interface IHookView {
    function active() external view returns (bool);
    function requestOutstanding() external view returns (bool);
}

interface IPriceSource {
    function latestPriceWad() external view returns (uint256, uint64);
}

/// Fork rehearsal: NO redeploy, NO contract change. Simplest verified no-redeploy
/// close of blockage #4 + epoch:
///   standalone `emergencyCloseAll` (owner, proven) -> `reconcile` (confirmed=0)
///   -> `EpochSettlement.beginClose` (`hook.disarm`+`adapter.setPaused`+Halting)
///   -> `reconcilePending` -> `unwind` -> `confirmUnwind`.
/// (We use standalone `emergencyCloseAll`, NOT `EpochSettlement.emergencyClose`,
/// which independently hit `marginAccount InsufficientFreeBalance`.)
contract EpochSettlementCloseForkTest is Test {
    address constant OWNER = 0xAD6433f3a49eb065e6470F231a3dc3Dee26F0f9d;
    address constant SETTLEMENT = 0x8a1665889D026914Ec1aA9b1E6Cf481A15446625;
    address constant ADAPTER = 0xbA48e32c771590143d9E46E86a92e3396b2f2C61;
    address constant HOOK = 0x1d6EB0C54358823baDBaD71A4F6cA840F1B50040;
    address constant PRICE_SOURCE = 0xb99cA4BC0AA34850D4184F5E0122b49f406402C6;

    function test_closeEpochNoRedeploy() public {
        if (!vm.envOr("RUN_FORK_TEST", false)) vm.skip(true);
        uint256 forkBlock = vm.envOr("FORK_BLOCK", uint256(69276098));
        vm.createSelectFork(vm.envOr("UNICHAIN_SEPOLIA_RPC_URL", string("https://sepolia.unichain.org")), forkBlock);

        IAdapter a = IAdapter(ADAPTER);
        ISettlement s = ISettlement(SETTLEMENT);
        IHookView h = IHookView(HOOK);
        (uint256 price,) = IPriceSource(PRICE_SOURCE).latestPriceWad();
        uint256 maxPriceWad = price * 101 / 100;

        assertTrue(a.aggregateVenueSizeWad() != 0, "existing short present");
        emit log_named_int("confirmedBefore", a.confirmedExposureWad());

        // 0) standalone full close (owner; no `setPaused`; bypasses `_reducePosition`/minMargin) + re-sync
        vm.prank(OWNER);
        a.emergencyCloseAll(maxPriceWad);
        a.reconcile();
        assertEq(a.aggregateVenueSizeWad(), 0, "short flattened");
        assertEq(a.confirmedExposureWad(), 0, "confirmed==0 after emergencyCloseAll+reconcile");

        // 1) begin close (owner): hook.disarm + adapter.setPaused + Halting; epoch still Active on vault
        vm.prank(OWNER);
        s.beginClose(1);
        assertFalse(h.active(), "hook disarmed");
        assertFalse(h.requestOutstanding(), "hook latch released");

        // 2) reconcile pending (permissionless)
        s.reconcilePending();

        // FUNDING: ensure venue's marginAccount freeBalance + USDC can cover `confirmUnwind`'s
        // `withdrawCollateral(adapter.depositedCollateral)`. Fund `freeBalance[venue]` via `marginAccount.deposit`.
        _fundMarginAccountForVenue(1_000_000_000);

        // 3) unwind (settlement-originated requestExposure 0; paused-bypassed; _decreaseShort no-op since flat)
        vm.prank(OWNER);
        s.unwind();
        s.confirmUnwind();
        assertEq(a.confirmedExposureWad(), 0, "confirmed==0 at confirmUnwind");
        emit log_named_uint("pendingAfter", a.pendingRequestId());
        // reached Step.Valuing; now `recordValue` + `finalize` (fresh price <=60s, proceeds <= lpVault USDC, reserve...)
        (uint256 px, uint64 obsAt) = IPriceSource(PRICE_SOURCE).latestPriceWad();
        vm.warp(obsAt); // satisfy recordValue MAX_PRICE_AGE=60 + observedAt<=now
        px;
        vm.prank(OWNER);
        s.recordValue(0);
        vm.prank(OWNER);
        s.finalize();
        assertEq(s.currentEpoch(), 1, "epoch finalized + currentEpoch advanced");
    }

    function _fundMarginAccountForVenue(uint256 amount) internal {
        address usdc = 0xFc5699215c669d859B7BCF384e10adf8A17081dE;
        address ma = 0x4AA9d72a0F2d58087Bac7CA4AAde78E64981218f;
        address venue = 0xa0Cee2ae27e944Fe4D7fbDeC01E0bef55F5E7b68;
        usdc; // silence
        // `marginAccount.applyFunding` is `onlyAuthorized`; `marginAccount.owner`=OWNER, NOT `msg.sender==venue`.
        // Credit `freeBalance[venue]`. (Accounting-level; combine with USDC backing.)
        vm.prank(OWNER);
        (bool ok,) = ma.call(abi.encodeWithSignature("applyFunding(address,int256)", venue, int256(amount)));
        require(ok, "applyFunding failed");
    }
}
