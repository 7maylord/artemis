// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title UnderwriterVault
/// @notice USDC ERC-4626 vault whose capital backs capped residual-coverage
/// policies. Contractual maxima are reserved before activation; while a policy
/// is active, entry and exit are frozen so ordinary withdrawals cannot spend
/// reserved capital. Premiums are pending escrow until activation succeeds.
contract UnderwriterVault is ERC4626, Ownable {
    using SafeERC20 for IERC20;

    struct Policy {
        uint64 id;
        uint256 maxPayout;
        uint256 reserved;
        uint256 premiumPending;
        uint256 premiumEarned;
        uint256 claimsPaid;
        uint256 entryCapital;
        uint16 coverageBps;
        uint16 maxPayoutBps;
        bytes32 termsHash;
        bool active;
        bool finalized;
        bool cancelled;
    }

    IERC20 public immutable assetToken;
    address public settlement;
    uint64 public currentEpoch;
    bool public frozen;
    bool public insolvent;

    uint256 public totalReserved;
    uint256 public totalPremiumPending;
    uint256 public totalPremiumEarned;

    mapping(uint64 => Policy) private _policies;

    event SettlementSet(address settlement);
    event PolicyReserved(uint64 indexed epochId, uint256 maxPayout, uint256 premium, bytes32 termsHash);
    event PolicyActivated(uint64 indexed epochId, uint256 premiumEarned);
    event PolicyCancelled(uint64 indexed epochId, uint256 premiumRefunded);
    event ClaimPaid(uint64 indexed epochId, address indexed to, uint256 amount);
    event PolicyFinalized(uint64 indexed epochId, uint256 unusedReleased);
    event InsolvencyFlagSet(bool insolvent);

    error Unauthorized();
    error BadAmount();
    error BadState();
    error Frozen();
    error InsolventVault();
    error ExceedsReservation();
    error UnknownPolicy();

    modifier onlySettlement() {
        if (msg.sender != settlement) revert Unauthorized();
        _;
    }

    constructor(address asset_, address owner_)
        ERC4626(IERC20(asset_))
        ERC20("Artemis Underwriter", "aUW")
        Ownable(owner_)
    {
        assetToken = IERC20(asset_);
    }

    function setSettlement(address settlement_) external onlyOwner {
        settlement = settlement_;
        emit SettlementSet(settlement_);
    }

    /// @dev Virtual offset makes a direct donation unprofitable for share inflation.
    function _decimalsOffset() internal pure override returns (uint8) {
        return 3;
    }

    // --- ERC-4626 freeze ---------------------------------------------------

    function maxDeposit(address) public view override returns (uint256) {
        if (frozen || insolvent) return 0;
        return super.maxDeposit(address(0));
    }

    function maxMint(address) public view override returns (uint256) {
        if (frozen || insolvent) return 0;
        return super.maxMint(address(0));
    }

    function maxRedeem(address) public view override returns (uint256) {
        if (frozen || insolvent) return 0;
        return super.maxRedeem(address(0));
    }

    function maxWithdraw(address) public view override returns (uint256) {
        if (frozen || insolvent) return 0;
        return super.maxWithdraw(address(0));
    }

    // --- policy lifecycle --------------------------------------------------

    /// @notice Reserve the full maximum payout and escrow the enrollment premium.
    /// @dev The settlement contract must have transferred premium into this vault
    /// (from LP capital) before calling; pending premiums are not yet yield.
    function reservePolicy(
        uint64 epochId,
        uint256 maxPayout,
        uint256 premium,
        uint256 entryCapital,
        uint16 coverageBps,
        uint16 maxPayoutBps,
        bytes32 termsHash
    ) external onlySettlement {
        if (epochId != currentEpoch + 1) revert BadState();
        Policy storage p = _policies[epochId];
        if (p.id != 0 || maxPayout == 0) revert BadState();
        uint256 freeAssets = totalAssets() - totalReserved;
        if (maxPayout > freeAssets) revert ExceedsReservation();

        p.id = epochId;
        p.maxPayout = maxPayout;
        p.reserved = maxPayout;
        p.premiumPending = premium;
        p.entryCapital = entryCapital;
        p.coverageBps = coverageBps;
        p.maxPayoutBps = maxPayoutBps;
        p.termsHash = termsHash;
        totalReserved += maxPayout;
        totalPremiumPending += premium;
        emit PolicyReserved(epochId, maxPayout, premium, termsHash);
    }

    function activatePolicy(uint64 epochId) external onlySettlement {
        Policy storage p = _policies[epochId];
        if (p.id != epochId || p.active || p.cancelled || p.finalized) revert BadState();
        uint256 premium = p.premiumPending;
        p.premiumPending = 0;
        p.premiumEarned = premium;
        totalPremiumPending -= premium;
        totalPremiumEarned += premium;
        p.active = true;
        frozen = true;
        emit PolicyActivated(epochId, premium);
    }

    /// @notice Activation-failure path: return pending premium and release reserve.
    function cancelPolicy(uint64 epochId) external onlySettlement {
        Policy storage p = _policies[epochId];
        if (p.id != epochId || p.active || p.cancelled || p.finalized) revert BadState();
        p.cancelled = true;
        p.reserved = 0;
        totalReserved -= p.maxPayout;
        uint256 premium = p.premiumPending;
        p.premiumPending = 0;
        totalPremiumPending -= premium;
        frozen = false;
        if (premium != 0) assetToken.safeTransfer(msg.sender, premium);
        emit PolicyCancelled(epochId, premium);
    }

    /// @notice Pay a covered shortfall. Bounded by the policy's remaining reservation.
    function payClaim(uint64 epochId, address to, uint256 amount) external onlySettlement {
        if (insolvent) revert InsolventVault();
        Policy storage p = _policies[epochId];
        if (p.id != epochId || !p.active || p.finalized) revert BadState();
        if (amount > p.reserved) revert ExceedsReservation();
        p.reserved -= amount;
        p.claimsPaid += amount;
        totalReserved -= amount;
        if (amount != 0) assetToken.safeTransfer(to, amount);
        emit ClaimPaid(epochId, to, amount);
    }

    /// @notice Release unused reserve and unfreeze after settlement.
    function finalizePolicy(uint64 epochId) external onlySettlement {
        Policy storage p = _policies[epochId];
        if (p.id != epochId || !p.active || p.finalized) revert BadState();
        uint256 unused = p.reserved;
        p.reserved = 0;
        p.finalized = true;
        totalReserved -= unused;
        frozen = false;
        currentEpoch = epochId;
        emit PolicyFinalized(epochId, unused);
    }

    function markInsolvent(bool value) external onlyOwner {
        insolvent = value;
        frozen = value || _anyActivePolicy();
        emit InsolvencyFlagSet(value);
    }

    function getPolicy(uint64 epochId) external view returns (Policy memory) {
        return _policies[epochId];
    }

    function _anyActivePolicy() internal view returns (bool) {
        Policy storage p = _policies[currentEpoch];
        return p.active && !p.finalized;
    }
}
