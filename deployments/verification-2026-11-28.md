# Final stack verification — November 28, 2026

Initial result: full-loop verification had not passed. Read-only RPC observations on
Unichain Sepolia and Reactive Lasna establish the following:

- Latest swap `0xc034909be8429567714c92368260c23e81c5871bc5294b918da40387e733c935`
  succeeded, but its receipt contains no Artemis hook signal. It is not a
  successful end-to-end hedge attempt.
- Hook active: true; current epoch: 1; next signal ID: 2; outstanding latch: false.
- Last signaled target: -65648049999999974 WAD. Latest desired target:
  -66296099999999974 WAD. Drift is approximately 0.987%, below the epoch's
  200-bps threshold; this explains the absence of a new signal.
- Adapter pending request: 0. Confirmed exposure and aggregate venue exposure:
  both 0. No current hedge has been confirmed.
- Reactive system debt: 13649800000000000 wei; relay balance:
  6914600000000000 wei. The balance is insufficient to cover that debt.
- Destination price source returned 1737837555447500000000 WAD with observation
  timestamp 1795881871. This is a point-in-time observation, not a future
  freshness guarantee.
- Managed LP pool read from the hook:
  `0x0f0287670fd2a914aaeebb8351a6219ec3aef997a3794be76e9d64ca3a6c5098`.
  The venue pool is separately
  `0x3c507c9cb887d7c62bba98fe8d3bdfaafd80ba4977d4f72235898ba7cd2776f8`.
  The strategy manifest's armed pool has been corrected to the live hook value.

Next live verification requires sufficient relay funding and debt clearance,
then a valid fresh signal and correlated Reactive/callback/venue receipts.
Do not count an ordinary successful swap or a cleared latch as hedge execution.

## Funded live attempt and settlement blocker

- Funded relay with 1 lREACT:
  `0xe31c990892e2252f81668e1982eb3bed5308e81c87b901e20ca7fde7b26b4f0b`.
- Cleared debt (verified zero):
  `0x359cd1c924e98b4cfb1a3e4267a746a12e45d424ef5ad0a5153384d56666c25a`.
- Origin swap / epoch 1, signal 2:
  `0x401e714255a5fb94944ede9e3e48a510d3265b2f3732303a1eeaae94f9cee30b`
  (Unichain block 69035426).
- Reactive hedge relay:
  `0x2bfd9478233a3137413dce38ce4fd1e90757a61f422b043cdd84ed57bb153372`
  (Lasna block 9473466).
- Successful execution callback:
  `0x66f9ffa9a6784b3ca442b52565ecccc35c8e3f2b047221f59a5e41b4d4cd5cd7`
  (Unichain block 69035428, gas 1105720). Venue short opened in this transaction.
- Origin-to-execution difference: 2 seconds using timestamps on the same
  Unichain chain. One sample does not establish an SLA.
- Explicit permissionless `fulfill(1)` confirmation:
  `0x87ebeb8ebcf83ab9c5e998f675c82ca4743ece7115a93ecc0380cdbe250612e1`.
  This was operator-triggered; do not describe this attempt as fully unattended.
- Confirmed and actual venue exposure: -67592200221356414 WAD; pending request: 0.
- Reactive settlement relay:
  `0xaa9b5ac1e2244737f6de9eecad5b0f5895ebb1881687241e02ceb9925ce7835c`.
- Final observed callback `settledRequest(1)` is false and hook latch is true.
  Read-only simulation of `settleHedge` from the authenticated proxy reverts
  with `0x7dc6505a` (`NotPending()`). The callback calls `sink.fulfill(1)` even
  though the confirmation event it is processing was emitted by that same
  successful fulfillment. Repeating fulfillment is rejected by the adapter.

Execution and explicit exposure confirmation passed. Automatic acknowledgement
failed its simulation and remains unverified on-chain. Fix terminal-order
handling and add a regression test covering the real adapter before redeployment.

## Local settlement fix

The callback now reads `getOrder` and transitions only pending orders. Matching
Confirmed/Expired orders proceed to acknowledgement without repeating the
transition; unknown requests and conflicting terminal outcomes revert. The mock
adapter now rejects repeated transitions, matching the real adapter. Regression
tests deploy the real adapter's default-profile artifact with a local mock venue.
Build default artifacts with `forge build` before running the reactive profile.
This source fix has not yet been deployed; the on-chain callback above still
has the original bug. A replacement callback also needs a deliberate recovery
plan for request 1 because its signal mappings reside in the old callback.
