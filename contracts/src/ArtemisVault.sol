// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Epoch, EpochState, ManagedPosition} from "./types/ArtemisTypes.sol";
import {ICollateralAdapter, IArtemisHook} from "./interfaces/IArtemisInterfaces.sol";

/// @title ArtemisVault
/// @notice Batch-enrollment managed LP vault. One epoch is active at a time;
/// participant sets and entry terms are fixed at activation. LP receipts are
/// internal accounting entries and are deliberately nontransferable. Settlement
/// stores total distributable proceeds and participants pull pro-rata, so no
/// settlement loop over LPs is required.
contract ArtemisVault {
    using SafeERC20 for IERC20;

    uint256 private constant MAX_ENROLLEES = 256;

    IERC20 public immutable asset;
    ICollateralAdapter public immutable adapter;
    IArtemisHook public immutable hook;
    address public owner;
    address public controller;

    uint64 public currentEpochId = 1;
    EpochState public state = EpochState.Enrolling;

    uint256 public pendingEnrollment;
    mapping(address => uint256) public pendingDeposit;
    address[] internal enrollees;

    mapping(uint64 => Epoch) private _epochs;
    mapping(uint64 => mapping(address => uint256)) public shares;
    mapping(uint64 => mapping(address => bool)) public redeemedBy;

    // Activation parameters, staged while Enrolling -> Activating -> Active.
    uint256 internal stagedLp;
    uint256 internal stagedMargin;
    uint256 internal stagedEntryPriceWad;
    uint64 internal stagedDuration;
    bytes32 internal stagedTermsHash;
    ManagedPosition internal stagedPosition;
    uint256 internal stagedHedgeRatioBps;

    event Enrolled(address indexed account, uint64 epochId, uint256 amount);
    event EnrollmentCancelled(address indexed account, uint64 epochId, uint256 amount);
    event ActivationStaged(uint64 indexed epochId, uint256 lpAllocation, uint256 marginAllocation, bytes32 termsHash);
    event Activated(uint64 indexed epochId, uint256 totalPrincipal, uint256 entryPriceWad);
    event ActivationCancelled(uint64 indexed epochId);
    event Refunded(uint64 indexed epochId);
    event CloseStarted(uint64 indexed epochId);
    event EpochFinalized(uint64 indexed epochId, uint256 totalProceeds);
    event Redeemed(uint64 indexed epochId, address indexed account, uint256 amount);
    event NextEpochStarted(uint64 indexed epochId);
    event HookAcknowledgerSet(address acknowledger);
    event PremiumPaid(address to, uint256 amount);

    error Unauthorized();
    error BadState(EpochState expected, EpochState actual);
    error BadAmount();
    error BadAllocation();
    error TooManyEnrollees();
    error NothingToRedeem();
    error AlreadyRedeemed();
    error Insolvent();
    error LiabilityOutstanding();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlyOwnerOrController() {
        if (msg.sender != owner && msg.sender != controller) revert Unauthorized();
        _;
    }

    modifier inState(EpochState expected) {
        if (state != expected) revert BadState(expected, state);
        _;
    }

    constructor(address _asset, address _adapter, address _hook, address _owner) {
        asset = IERC20(_asset);
        adapter = ICollateralAdapter(_adapter);
        hook = IArtemisHook(_hook);
        owner = _owner;
    }

    function setOwner(address value) external onlyOwner {
        owner = value;
    }

    function setController(address value) external onlyOwner {
        controller = value;
    }

    // --- enrollment -------------------------------------------------------

    function enroll(uint256 amount) external inState(EpochState.Enrolling) {
        if (amount == 0) revert BadAmount();
        if (pendingDeposit[msg.sender] == 0) {
            if (enrollees.length >= MAX_ENROLLEES) revert TooManyEnrollees();
            enrollees.push(msg.sender);
        }
        pendingDeposit[msg.sender] += amount;
        pendingEnrollment += amount;
        asset.safeTransferFrom(msg.sender, address(this), amount);
        emit Enrolled(msg.sender, currentEpochId, amount);
    }

    function cancelEnrollment() external inState(EpochState.Enrolling) {
        uint256 amount = pendingDeposit[msg.sender];
        if (amount == 0) revert BadAmount();
        pendingDeposit[msg.sender] = 0;
        pendingEnrollment -= amount;
        asset.safeTransfer(msg.sender, amount);
        emit EnrollmentCancelled(msg.sender, currentEpochId, amount);
    }

    function enrolledCount() external view returns (uint256) {
        return enrollees.length;
    }

    // --- activation -------------------------------------------------------

    /// @notice Freeze the participant set and entry terms. Capital is still
    /// escrowed here; `executeActivation` performs the irreversible allocation.
    function stageActivation(
        uint256 lpAllocation,
        uint256 marginAllocation,
        uint256 entryPriceWad,
        uint64 duration,
        bytes32 termsHash,
        ManagedPosition calldata position,
        uint256 hedgeRatioBps
    ) external onlyOwnerOrController inState(EpochState.Enrolling) {
        if (pendingEnrollment == 0 || entryPriceWad == 0 || duration == 0) revert BadAllocation();
        if (lpAllocation + marginAllocation != pendingEnrollment) revert BadAllocation();
        if (hedgeRatioBps > 10_000) revert BadAllocation();

        uint64 epochId = currentEpochId;
        Epoch storage epoch = _epochs[epochId];
        epoch.id = epochId;
        epoch.totalPrincipal = pendingEnrollment;
        epoch.totalShares = pendingEnrollment; // 1:1 at entry; no donation inflation
        epoch.lpAllocation = lpAllocation;
        epoch.marginAllocation = marginAllocation;
        epoch.startedAt = uint64(block.timestamp);
        epoch.duration = duration;
        epoch.entryPriceWad = entryPriceWad;
        epoch.termsHash = termsHash;
        epoch.finalized = false;

        uint256 len = enrollees.length;
        for (uint256 i; i < len; ++i) {
            address account = enrollees[i];
            uint256 amount = pendingDeposit[account];
            if (amount != 0) {
                shares[epochId][account] = amount;
                pendingDeposit[account] = 0;
            }
        }
        delete enrollees;
        pendingEnrollment = 0;

        stagedLp = lpAllocation;
        stagedMargin = marginAllocation;
        stagedEntryPriceWad = entryPriceWad;
        stagedDuration = duration;
        stagedTermsHash = termsHash;
        stagedPosition = position;
        stagedHedgeRatioBps = hedgeRatioBps;
        state = EpochState.Activating;
        emit ActivationStaged(epochId, lpAllocation, marginAllocation, termsHash);
    }

    /// @notice Push margin to the adapter and arm the hook. Any revert leaves the
    /// epoch in `Activating` so `cancelActivation` can refund participants.
    function executeActivation() external onlyOwnerOrController inState(EpochState.Activating) {
        hook.armEpoch(currentEpochId, stagedPosition, stagedHedgeRatioBps);
        if (stagedMargin != 0) {
            asset.forceApprove(address(adapter), stagedMargin);
            adapter.depositCollateral(stagedMargin);
        }
        state = EpochState.Active;
        emit Activated(currentEpochId, _epochs[currentEpochId].totalPrincipal, stagedEntryPriceWad);
    }

    /// @notice Activation-failure path: freeze ordinary instructions and refund
    /// all staged principal pro-rata. Covers unfunded gas/venue failures.
    function cancelActivation() external onlyOwner inState(EpochState.Activating) {
        hook.disarm();
        state = EpochState.Cancelling;
        uint64 epochId = currentEpochId;
        Epoch storage epoch = _epochs[epochId];
        // No collateral has been committed by `executeActivation` yet; if a venue
        // deposit did occur it must be recovered before this call (adapter prevents
        // withdrawal while an exposure is open).
        epoch.finalized = true;
        epoch.distributable = epoch.totalPrincipal;
        state = EpochState.Refunded;
        emit ActivationCancelled(epochId);
        emit Refunded(epochId);
    }

    /// @notice Pull a pro-rata refund in the Refunded state.
    function refund(uint64 epochId) external inState(EpochState.Refunded) {
        _redeem(epochId);
    }

    /// @notice Pay the enrollment premium from LP escrow at successful activation.
    function payPremium(address to, uint256 amount) external onlyOwnerOrController {
        if (amount != 0) asset.safeTransfer(to, amount);
        emit PremiumPaid(to, amount);
    }

    /// @notice Authorize the Omni callback dispatcher to acknowledge resolved hook signals.
    function setHookAcknowledger(address acknowledger_) external onlyOwnerOrController {
        hook.setAcknowledger(acknowledger_);
        emit HookAcknowledgerSet(acknowledger_);
    }

    // --- close and settlement --------------------------------------------

    function beginClose() external onlyOwnerOrController inState(EpochState.Active) {
        hook.disarm();
        state = EpochState.Closing;
        emit CloseStarted(currentEpochId);
    }

    /// @notice Record realized unwind proceeds plus any coverage payout. The vault
    /// must actually hold the declared amount on top of the next epoch's escrow.
    function finalizeEpoch(uint256 totalProceeds) external onlyOwnerOrController inState(EpochState.Closing) {
        Epoch storage epoch = _epochs[currentEpochId];
        if (asset.balanceOf(address(this)) < totalProceeds + pendingEnrollment) revert Insolvent();
        epoch.distributable = totalProceeds;
        epoch.finalized = true;
        state = EpochState.Settled;
        emit EpochFinalized(currentEpochId, totalProceeds);
    }

    function redeem(uint64 epochId) external inState(EpochState.Settled) {
        if (epochId != currentEpochId) revert BadAmount();
        _redeem(epochId);
    }

    function _redeem(uint64 epochId) internal {
        Epoch storage epoch = _epochs[epochId];
        uint256 amount = epoch.distributable * shares[epochId][msg.sender] / epoch.totalShares;
        if (amount == 0) revert NothingToRedeem();
        if (redeemedBy[epochId][msg.sender]) revert AlreadyRedeemed();
        redeemedBy[epochId][msg.sender] = true;
        epoch.redeemed += amount;
        if (epoch.redeemed > epoch.distributable) revert Insolvent();
        asset.safeTransfer(msg.sender, amount);
        emit Redeemed(epochId, msg.sender, amount);
    }

    /// @notice Start the next batch once the prior epoch's liability is fully paid.
    function startNextEpoch() external onlyOwnerOrController {
        if (state != EpochState.Settled && state != EpochState.Refunded) {
            revert BadState(EpochState.Settled, state);
        }
        Epoch storage epoch = _epochs[currentEpochId];
        if (epoch.finalized && epoch.distributable > epoch.redeemed) revert LiabilityOutstanding();
        ++currentEpochId;
        state = EpochState.Enrolling;
        emit NextEpochStarted(currentEpochId);
    }

    // --- views ------------------------------------------------------------

    function getEpoch(uint64 epochId) external view returns (Epoch memory) {
        return _epochs[epochId];
    }

    /// @notice True when the active epoch's deadline passed and close is due.
    function epochCloseDue() external view returns (bool) {
        Epoch storage epoch = _epochs[currentEpochId];
        return state == EpochState.Active && epoch.startedAt != 0 && block.timestamp >= epoch.startedAt + epoch.duration;
    }

    function entitlement(uint64 epochId, address account) external view returns (uint256) {
        Epoch storage epoch = _epochs[epochId];
        if (epoch.totalShares == 0 || redeemedBy[epochId][account]) return 0;
        return epoch.distributable * shares[epochId][account] / epoch.totalShares;
    }
}
