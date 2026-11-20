// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IHedgeVenue} from "./interfaces/IHedgeVenue.sol";
import {HedgeOrder, OrderStatus} from "./types/ArtemisTypes.sol";
import {ExposureMath} from "./libraries/ExposureMath.sol";

/// @title UniPerpHedgeAdapter
/// @notice Owns its collateral and venue positions and executes absolute-target
/// short hedges. Requested, pending and confirmed exposures are kept separate:
/// `confirmedExposureWad` is ONLY ever written from the venue's actual state.
/// @dev The venue surface is abstracted by `IHedgeVenue`. The production adapter
/// must be pointed at the real UniPerp adapter contract; tests use a labelled
/// MockHedgeVenue. No external venue calls happen in any v4 swap callback.
contract UniPerpHedgeAdapter {
    using SafeERC20 for IERC20;

    uint256 private constant BPS = 10_000;
    uint256 private constant MAX_SLIPPAGE_BPS = 1_000; // 10%
    uint256 private constant MAX_POSITIONS = 32;

    IERC20 public immutable collateralAsset;
    IHedgeVenue public immutable venue;
    uint256 public immutable marketId;
    address public vault;
    address public controller;
    address public immutable owner;
    address public settlement;

    bool public paused;
    uint256 public minMarginRatioWad = 0.1e18;
    uint64 public nextRequestId = 1;
    uint64 public pendingRequestId;
    uint256 public depositedCollateral;
    int256 public confirmedExposureWad;
    int256 public requestedExposureWad;

    mapping(uint64 => HedgeOrder) public orders;

    event CollateralDeposited(uint256 amount);
    event CollateralWithdrawn(uint256 amount);
    event ExposureRequested(
        uint64 indexed requestId,
        uint64 epochId,
        int256 targetExposureWad,
        uint256 collateralDelta,
        uint256 minPriceWad,
        uint256 maxPriceWad,
        uint64 expiry
    );
    event ExposureConfirmed(uint64 indexed requestId, int256 confirmedExposureWad);
    event ExposureRequestExpired(uint64 indexed requestId, int256 confirmedExposureWad);
    event ExposureReconciled(int256 confirmedExposureWad);
    event MinMarginRatioSet(uint256 minMarginRatioWad);
    event ControllerSet(address controller);
    event PausedSet(bool paused);

    error Unauthorized();
    error Paused();
    error ActiveRequest();
    error NoActiveRequest();
    error BadTarget();
    error BadPrice();
    error BadSlippage();
    error BadExpiry();
    error UnknownRequest();
    error NotPending();
    error WrongRequest();
    error StillPending();
    error NonzeroExposure();
    error InsufficientCollateral();
    error MarginTooLow();
    error TooManyPositions();

    modifier onlyVault() {
        if (msg.sender != vault) revert Unauthorized();
        _;
    }

    modifier onlyVaultOrSettlement() {
        if (msg.sender != vault && msg.sender != settlement) revert Unauthorized();
        _;
    }

    modifier onlyController() {
        if (msg.sender != controller && msg.sender != settlement) revert Unauthorized();
        // Settlement must still be able to unwind while ordinary signals are halted.
        if (paused && msg.sender != settlement) revert Paused();
        _;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlyOwnerOrSettlement() {
        if (msg.sender != owner && msg.sender != settlement) revert Unauthorized();
        _;
    }

    constructor(
        address _collateralAsset,
        address _venue,
        uint256 _marketId,
        address _vault,
        address _controller,
        address _owner
    ) {
        collateralAsset = IERC20(_collateralAsset);
        venue = IHedgeVenue(_venue);
        marketId = _marketId;
        vault = _vault;
        controller = _controller;
        owner = _owner;
    }

    // --- configuration ----------------------------------------------------

    function setSettlement(address value) external onlyOwner {
        settlement = value;
    }

    /// @notice One-time controller wiring: the Omni callback contract is deployed
    /// after this adapter, so its address cannot be an immutable constructor arg.
    function setController(address value) external onlyOwner {
        if (controller != owner) revert Unauthorized();
        controller = value;
        emit ControllerSet(value);
    }

    function setVault(address value) external onlyOwner {
        vault = value;
    }

    function setMinMarginRatioWad(uint256 value) external onlyOwner {
        minMarginRatioWad = value;
        emit MinMarginRatioSet(value);
    }

    function setPaused(bool value) external onlyOwnerOrSettlement {
        paused = value;
        emit PausedSet(value);
    }

    // --- collateral -------------------------------------------------------

    function depositCollateral(uint256 amount) external onlyVault {
        if (amount == 0) revert InsufficientCollateral();
        collateralAsset.safeTransferFrom(msg.sender, address(this), amount);
        collateralAsset.forceApprove(address(venue), amount);
        venue.depositCollateral(address(collateralAsset), amount);
        depositedCollateral += amount;
        emit CollateralDeposited(amount);
    }

    function withdrawCollateral(uint256 amount) external onlyVaultOrSettlement {
        if (pendingRequestId != 0) revert StillPending();
        if (aggregateVenueExposureWad() != 0) revert NonzeroExposure();
        if (amount > depositedCollateral) revert InsufficientCollateral();
        venue.withdrawCollateral(address(collateralAsset), amount);
        collateralAsset.safeTransfer(vault, amount);
        depositedCollateral -= amount;
        emit CollateralWithdrawn(amount);
    }

    // --- instruction lifecycle -------------------------------------------

    /// @notice Submit a new absolute short-exposure target. Returns a request ID
    /// that must later be confirmed or expired via venue-state reconciliation.
    function requestExposure(
        uint64 epochId,
        int256 targetWad,
        uint256 collateralDelta,
        uint256 ethPriceWad,
        uint256 maxSlippageBps,
        uint64 expiry
    ) external onlyController returns (uint64 requestId) {
        if (paused && msg.sender != settlement) revert Paused();
        if (pendingRequestId != 0) revert ActiveRequest();
        if (targetWad > 0) revert BadTarget(); // MVP: shorts only
        if (ethPriceWad == 0) revert BadPrice();
        if (maxSlippageBps > MAX_SLIPPAGE_BPS) revert BadSlippage();
        if (expiry <= block.timestamp) revert BadExpiry();

        uint256 minPriceWad = ethPriceWad * (BPS - maxSlippageBps) / BPS;
        uint256 maxPriceWad = ethPriceWad * (BPS + maxSlippageBps) / BPS;

        requestId = nextRequestId++;
        int256 delta = targetWad - confirmedExposureWad;

        if (delta < 0) {
            _increaseShort(ExposureMath.abs(delta), collateralDelta, minPriceWad);
        } else if (delta > 0) {
            _decreaseShort(ExposureMath.abs(delta), maxPriceWad);
        }
        _checkMargins();

        orders[requestId] = HedgeOrder({
            requestId: requestId,
            epochId: epochId,
            targetExposureWad: targetWad,
            collateralDelta: collateralDelta,
            minPriceWad: minPriceWad,
            maxPriceWad: maxPriceWad,
            createdAt: uint64(block.timestamp),
            expiry: expiry,
            status: OrderStatus.Pending
        });
        pendingRequestId = requestId;
        requestedExposureWad = targetWad;
        emit ExposureRequested(requestId, epochId, targetWad, collateralDelta, minPriceWad, maxPriceWad, expiry);
    }

    /// @notice Confirm a request by reading the venue's real position state.
    /// Never trusts the submitted target or assumes a full fill.
    function fulfill(uint64 requestId) external {
        HedgeOrder storage order = orders[requestId];
        if (order.requestId == 0) revert UnknownRequest();
        if (order.status != OrderStatus.Pending) revert NotPending();
        if (pendingRequestId == requestId) pendingRequestId = 0;
        order.status = OrderStatus.Confirmed;
        int256 actual = aggregateVenueExposureWad();
        confirmedExposureWad = actual;
        emit ExposureConfirmed(requestId, actual);
    }

    /// @notice Expire an unresolved request after its deadline. Partially filled
    /// venue positions are retained in the confirmed exposure; recovery is a
    /// separate, explicit action.
    function expire(uint64 requestId) external {
        HedgeOrder storage order = orders[requestId];
        if (order.requestId == 0) revert UnknownRequest();
        if (order.status != OrderStatus.Pending) revert NotPending();
        if (block.timestamp <= order.expiry) revert BadExpiry();
        if (pendingRequestId == requestId) pendingRequestId = 0;
        order.status = OrderStatus.Expired;
        int256 actual = aggregateVenueExposureWad();
        confirmedExposureWad = actual;
        emit ExposureRequestExpired(requestId, actual);
    }

    /// @notice Permissionless recovery: resync confirmed exposure with the venue.
    function reconcile() external {
        int256 actual = aggregateVenueExposureWad();
        confirmedExposureWad = actual;
        emit ExposureReconciled(actual);
    }

    /// @notice Owner recovery path when paused: close every open venue position.
    function emergencyCloseAll(uint256 maxPriceWad) external onlyOwnerOrSettlement {
        uint256 count = _positionCount();
        for (uint256 i; i < count; ++i) {
            uint256 id = venue.ownedPositionIdAt(address(this), 0);
            venue.closeShort(id, maxPriceWad);
        }
        int256 actual = aggregateVenueExposureWad();
        confirmedExposureWad = actual;
        emit ExposureReconciled(actual);
    }

    // --- views ------------------------------------------------------------

    function aggregateVenueSizeWad() public view returns (uint256 total) {
        uint256 count = _positionCount();
        for (uint256 i; i < count; ++i) {
            uint256 id = venue.ownedPositionIdAt(address(this), i);
            total += venue.positionSizeWad(id);
        }
    }

    function aggregateVenueExposureWad() public view returns (int256) {
        return -int256(aggregateVenueSizeWad());
    }

    function freeCollateral() external view returns (uint256) {
        return venue.freeCollateral(address(this), address(collateralAsset));
    }

    function getOrder(uint64 requestId) external view returns (HedgeOrder memory) {
        return orders[requestId];
    }

    // --- internals --------------------------------------------------------

    function _positionCount() internal view returns (uint256 count) {
        count = venue.ownedPositionCount(address(this));
        if (count > MAX_POSITIONS) revert TooManyPositions();
    }

    function _increaseShort(uint256 sizeDeltaWad, uint256 collateralDelta, uint256 minPriceWad) internal {
        uint256 existing = aggregateVenueSizeWad();
        if (existing == 0) {
            venue.openShort(marketId, collateralDelta, sizeDeltaWad, minPriceWad);
        } else {
            uint256 id = venue.ownedPositionIdAt(address(this), 0);
            venue.increaseShort(id, collateralDelta, sizeDeltaWad, minPriceWad);
        }
    }

    function _decreaseShort(uint256 sizeDeltaWad, uint256 maxPriceWad) internal {
        uint256 count = _positionCount();
        if (count == 0) return;

        uint256[] memory ids = new uint256[](count);
        uint256[] memory sizes = new uint256[](count);
        bool[] memory closeFull = new bool[](count);
        uint256 total;
        uint256 largest;
        for (uint256 i; i < count; ++i) {
            ids[i] = venue.ownedPositionIdAt(address(this), i);
            sizes[i] = venue.positionSizeWad(ids[i]);
            total += sizes[i];
            if (sizes[i] > sizes[largest]) largest = i;
        }
        if (sizeDeltaWad >= total) {
            for (uint256 i; i < count; ++i) {
                closeFull[i] = true;
            }
        } else {
            uint256 partialIndex = type(uint256).max;
            uint256 partialAmount;
            if (sizeDeltaWad > total - sizes[largest]) {
                // The largest position absorbs the remainder.
                partialIndex = largest;
                partialAmount = sizeDeltaWad - (total - sizes[largest]);
                for (uint256 i; i < count; ++i) {
                    if (i != partialIndex) closeFull[i] = true;
                }
            } else {
                // Close whole smaller positions, partially reducing only the last.
                uint256 remaining = sizeDeltaWad;
                for (uint256 i; i < count; ++i) {
                    if (i == largest) continue;
                    if (remaining >= sizes[i]) {
                        closeFull[i] = true;
                        remaining -= sizes[i];
                    } else {
                        partialIndex = i;
                        partialAmount = remaining;
                        remaining = 0;
                        break;
                    }
                }
            }
            if (partialIndex != type(uint256).max) {
                // Partial reductions must happen before any full close: some
                // venues release all margin on a close, leaving none to unlock.
                venue.decreaseShort(ids[partialIndex], 0, partialAmount, maxPriceWad);
            }
        }
        for (uint256 i; i < count; ++i) {
            if (closeFull[i]) venue.closeShort(ids[i], maxPriceWad);
        }
    }

    function _checkMargins() internal view {
        if (minMarginRatioWad == 0) return;
        uint256 count = _positionCount();
        for (uint256 i; i < count; ++i) {
            uint256 id = venue.ownedPositionIdAt(address(this), i);
            if (venue.marginRatioWad(id) < minMarginRatioWad) revert MarginTooLow();
        }
    }
}
