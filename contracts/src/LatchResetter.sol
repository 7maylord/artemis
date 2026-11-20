// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Tiny operational helper used once to release a stuck hook signal
/// latch when a cross-chain callback was skipped before acknowledgement.
contract LatchResetter {
    function acknowledge(address hook, uint64 requestId) external {
        (bool ok,) = hook.call(abi.encodeWithSignature("acknowledge(uint64)", requestId));
        require(ok, "acknowledge failed");
    }
}
