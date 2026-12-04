// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ArtemisVault} from "./ArtemisVault.sol";
import {UniPerpHedgeAdapter} from "./UniPerpHedgeAdapter.sol";
import {UnderwriterVault} from "./UnderwriterVault.sol";

interface IPriceSource {
    /// @notice WAD quote-per-ETH price and its observation timestamp.
    function latestPriceWad() external view returns (uint256 priceWad, uint64 observedAt);
}

/// @title EpochSettlement
/// @notice Resumable epoch close and coverage settlement. Proceeds are never
/// guessed: the realized amount must already be held by the LP vault, and the
/// settlement price must come from a fresh observation. Ordinary hedge signals
/// are halted for the whole close, so a delayed callback cannot reopen a short.
contract EpochSettlement is Ownable {
    enum Step {
        Idle,
        Armed,
        Active,
        Halting,
        Reconciled,
        Unwinding,
        Valuing,
        Finalized
    }

    struct Settlement {
        uint64 epochId;
        Step step;
        uint256 entryCapital;
        uint256 entryPriceWad;
        uint256 settlementPriceWad;
        uint64 observationTime;
        uint256 totalProceeds;
        uint256 benchmarkWad;
        uint256 shortfall;
        uint256 payout;
        uint16 coverageBps;
        uint16 maxPayoutBps;
        uint64 unwindRequestId;
        bytes32 termsHash;
    }

    uint256 private constant BPS = 10_000;
    /// @dev Matches every other price-age bound in the system (ChainlinkPriceAdapter.maxAge,
    /// ArtemisCallback and ArtemisReactive observation ages are all 24h). The Chainlink ETH/USD feed on
    /// Unichain Sepolia updates every ~10 min on average with gaps up to ~75 min, so a tight bound
    /// (the original 60 s) made recordValue unreachable ~90% of the time.
    uint256 public constant MAX_PRICE_AGE = 24 hours;

    ArtemisVault public immutable lpVault;
    UniPerpHedgeAdapter public immutable adapter;
    UnderwriterVault public immutable underwriter;
    IPriceSource public immutable priceSource;
    IERC20 public immutable asset;

    uint64 public currentEpoch;
    mapping(uint64 => Settlement) private _settlements;

    event PolicyArmed(uint64 indexed epochId, uint256 maxPayout, uint256 premium);
    event PolicyActivated(uint64 indexed epochId);
    event ActivationCancelled(uint64 indexed epochId);
    event CloseStarted(uint64 indexed epochId);
    event CloseReconciled(uint64 indexed epochId);
    event UnwindRequested(uint64 indexed epochId, uint64 requestId);
    event UnwindConfirmed(uint64 indexed epochId, int256 confirmedExposureWad);
    event ValueRecorded(uint64 indexed epochId, uint256 proceeds, uint256 benchmarkWad, uint256 shortfall);
    event EpochSettled(uint64 indexed epochId, uint256 payout, uint256 totalDistributed);
    event NextEpochStarted(uint64 indexed epochId);

    error Unauthorized();
    error BadState(Step expected, Step actual);
    error BadEpoch();
    error BadPrice();
    error BadProceeds();
    error UnknownEpoch();
    error RequestNotExpired();

    modifier inStep(Step expected) {
        uint64 epochId = currentEpoch + 1;
        if (_settlements[epochId].step != expected) revert BadState(expected, _settlements[epochId].step);
        _;
    }

    /// @param currentEpoch_ Last settled epoch id (0 for a fresh stack). Lets a replacement settlement
    /// take over after an epoch has been finalized by its predecessor.
    constructor(
        address lpVault_,
        address adapter_,
        address underwriter_,
        address priceSource_,
        address owner_,
        uint64 currentEpoch_
    ) Ownable(owner_) {
        currentEpoch = currentEpoch_;
        lpVault = ArtemisVault(lpVault_);
        adapter = UniPerpHedgeAdapter(adapter_);
        underwriter = UnderwriterVault(underwriter_);
        priceSource = IPriceSource(priceSource_);
        asset = IERC20(address(lpVault.asset()));
    }

    // --- policy before activation -----------------------------------------

    function arm(
        uint64 epochId,
        uint256 entryCapital,
        uint256 entryPriceWad,
        uint16 coverageBps,
        uint16 maxPayoutBps,
        uint256 premium,
        bytes32 termsHash
    ) external onlyOwner {
        if (epochId != currentEpoch + 1) revert BadEpoch();
        if (coverageBps > BPS || maxPayoutBps > BPS || entryCapital == 0 || entryPriceWad == 0) revert BadPrice();
        Settlement storage s = _settlements[epochId];
        if (s.epochId != 0) revert BadEpoch();

        uint256 maxPayout = entryCapital * maxPayoutBps / BPS;
        s.epochId = epochId;
        s.step = Step.Armed;
        s.entryCapital = entryCapital;
        s.entryPriceWad = entryPriceWad;
        s.coverageBps = coverageBps;
        s.maxPayoutBps = maxPayoutBps;
        s.termsHash = termsHash;

        if (premium != 0) lpVault.payPremium(address(underwriter), premium);
        underwriter.reservePolicy(epochId, maxPayout, premium, entryCapital, coverageBps, maxPayoutBps, termsHash);
        emit PolicyArmed(epochId, maxPayout, premium);
    }

    function activate(uint64 epochId) external onlyOwner inStep(Step.Armed) {
        if (epochId != currentEpoch + 1) revert BadEpoch();
        underwriter.activatePolicy(epochId);
        _settlements[epochId].step = Step.Active;
        emit PolicyActivated(epochId);
    }

    function cancelActivation(uint64 epochId) external onlyOwner inStep(Step.Armed) {
        if (epochId != currentEpoch + 1) revert BadEpoch();
        uint256 premium = underwriter.getPolicy(epochId).premiumPending;
        underwriter.cancelPolicy(epochId);
        if (premium != 0) asset.transfer(address(lpVault), premium);
        _settlements[epochId].step = Step.Idle;
        emit ActivationCancelled(epochId);
    }

    // --- resumable close ---------------------------------------------------

    function beginClose(uint64 epochId) external onlyOwner inStep(Step.Active) {
        if (epochId != currentEpoch + 1) revert BadEpoch();
        lpVault.beginClose();
        adapter.setPaused(true);
        _settlements[epochId].step = Step.Halting;
        emit CloseStarted(epochId);
    }

    /// @notice Reconcile any outstanding order. Permissionless so a stalled
    /// keeper cannot block settlement; expired requests are explicitly expired.
    function reconcilePending() external inStep(Step.Halting) {
        uint64 requestId = adapter.pendingRequestId();
        if (requestId != 0) {
            uint64 expiry = adapter.getOrder(requestId).expiry;
            if (block.timestamp <= expiry) revert RequestNotExpired();
            adapter.expire(requestId);
        }
        _settlements[currentEpoch + 1].step = Step.Reconciled;
        emit CloseReconciled(currentEpoch + 1);
    }

    function unwind() external onlyOwner inStep(Step.Reconciled) {
        uint64 epochId = currentEpoch + 1;
        (uint256 priceWad,) = priceSource.latestPriceWad();
        uint64 requestId = adapter.requestExposure(epochId, 0, 0, priceWad, 100, uint64(block.timestamp + 300));
        _settlements[epochId].unwindRequestId = requestId;
        _settlements[epochId].step = Step.Unwinding;
        emit UnwindRequested(epochId, requestId);
    }

    function confirmUnwind() external inStep(Step.Unwinding) {
        uint64 epochId = currentEpoch + 1;
        uint64 requestId = _settlements[epochId].unwindRequestId;
        adapter.fulfill(requestId);
        int256 confirmed = adapter.confirmedExposureWad();
        if (confirmed != 0) revert BadState(Step.Valuing, Step.Unwinding);
        uint256 margin = adapter.depositedCollateral();
        if (margin != 0) adapter.withdrawCollateral(margin);
        _settlements[epochId].step = Step.Valuing;
        emit UnwindConfirmed(epochId, confirmed);
    }

    /// @notice One settlement-price observation and one realized-proceeds ledger.
    function recordValue(uint256 totalProceeds) external onlyOwner inStep(Step.Valuing) {
        (uint256 priceWad, uint64 observedAt) = priceSource.latestPriceWad();
        if (
            priceWad == 0 || observedAt == 0 || observedAt > block.timestamp
                || block.timestamp > observedAt + MAX_PRICE_AGE
        ) {
            revert BadPrice();
        }
        if (asset.balanceOf(address(lpVault)) < totalProceeds) revert BadProceeds();

        Settlement storage s = _settlements[currentEpoch + 1];
        s.settlementPriceWad = priceWad;
        s.observationTime = observedAt;
        s.totalProceeds = totalProceeds;
        // HODL-relative benchmark, in the same units as entryCapital.
        s.benchmarkWad = s.entryCapital * priceWad / s.entryPriceWad;
        s.shortfall = s.benchmarkWad > totalProceeds ? s.benchmarkWad - totalProceeds : 0;
        uint256 covered = s.shortfall * s.coverageBps / BPS;
        uint256 cap = s.entryCapital * s.maxPayoutBps / BPS;
        uint256 reserved = underwriter.getPolicy(s.epochId).reserved;
        s.payout = _min(covered, _min(cap, reserved));
        s.step = Step.Valuing;
        emit ValueRecorded(s.epochId, totalProceeds, s.benchmarkWad, s.shortfall);
    }

    function finalize() external onlyOwner inStep(Step.Valuing) {
        Settlement storage s = _settlements[currentEpoch + 1];
        if (s.settlementPriceWad == 0) revert BadState(Step.Finalized, Step.Valuing);
        underwriter.payClaim(s.epochId, address(lpVault), s.payout);
        lpVault.finalizeEpoch(s.totalProceeds + s.payout);
        underwriter.finalizePolicy(s.epochId);
        s.step = Step.Finalized;
        currentEpoch = s.epochId;
        emit EpochSettled(s.epochId, s.payout, s.totalProceeds + s.payout);
    }

    /// @notice Recovery path if the venue close failed: flatten via the adapter's
    /// owner-only emergency close, then resume through confirmUnwind.
    function emergencyClose(uint256 maxPriceWad) external onlyOwner {
        adapter.emergencyCloseAll(maxPriceWad);
    }

    function startNextEpoch() external onlyOwner {
        // `finalize` advances currentEpoch, so this checks the just-settled
        // epoch rather than the inStep modifier's currentEpoch + 1.
        if (_settlements[currentEpoch].step != Step.Finalized) {
            revert BadState(Step.Finalized, _settlements[currentEpoch].step);
        }
        adapter.setPaused(false);
        lpVault.startNextEpoch();
        emit NextEpochStarted(lpVault.currentEpochId());
    }

    function getSettlement(uint64 epochId) external view returns (Settlement memory) {
        return _settlements[epochId];
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }
}
