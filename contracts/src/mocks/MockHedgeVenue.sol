// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IHedgeVenue} from "../interfaces/IHedgeVenue.sol";
import {ExposureMath} from "../libraries/ExposureMath.sol";

/// @title MockHedgeVenue
/// @notice LABELLED LOCAL TEST DOUBLE. Deterministic perps venue used for adapter
/// development only. It synchronously fills at `priceWad`, optionally at a
/// fraction of the requested size (`fillFractionBps`) to exercise partial-fill
/// reconciliation. It is NOT a UniPerp integration and must not be presented as
/// live venue evidence.
contract MockHedgeVenue is IHedgeVenue {
    bool public automaticMargin;

    /// @dev Optional 1x margin allocation, matching UniPerpVenue's zero-delta API.
    function setAutomaticMargin(bool enabled) external {
        automaticMargin = enabled;
    }
    IERC20 public immutable asset;
    uint8 public immutable collateralDecimals;

    uint256 public priceWad = 2_000e18;
    uint256 public fillFractionBps = 10_000;
    uint256 private nextPositionId = 1;

    struct Position {
        address owner;
        uint256 marketId;
        uint256 collateral;
        uint256 sizeWad;
        uint256 openPriceWad;
        bool open;
    }

    mapping(uint256 => Position) private positions;
    uint256[] private allPositionIds;
    mapping(address => uint256) private balances;
    mapping(address => uint256) private locked;

    event PriceSet(uint256 priceWad);
    event FillFractionSet(uint256 fillFractionBps);
    event ShortOpened(
        uint256 indexed id,
        address indexed owner,
        uint256 marketId,
        uint256 collateral,
        uint256 sizeWad,
        uint256 priceWad
    );
    event ShortIncreased(uint256 indexed id, uint256 collateralDelta, uint256 sizeDeltaWad, uint256 priceWad);
    event ShortDecreased(uint256 indexed id, uint256 collateralReleased, uint256 sizeDeltaWad, int256 realizedPnlWad);
    event ShortClosed(uint256 indexed id, uint256 collateralReleased, int256 realizedPnlWad);

    error ZeroSize();
    error BadPrice();
    error NotOwner();
    error UnknownPosition();
    error InsufficientBalance();
    error TooMuchSize();

    constructor(address _asset) {
        asset = IERC20(_asset);
        collateralDecimals = IERC20Metadata(_asset).decimals();
    }

    // --- test controls ----------------------------------------------------

    function setPrice(uint256 _priceWad) external {
        require(_priceWad > 0, BadPrice());
        priceWad = _priceWad;
        emit PriceSet(_priceWad);
    }

    function setFillFractionBps(uint256 _bps) external {
        require(_bps <= 10_000, BadPrice());
        fillFractionBps = _bps;
        emit FillFractionSet(_bps);
    }

    // --- IHedgeVenue ------------------------------------------------------

    function depositCollateral(address _asset, uint256 amount) external override {
        require(_asset == address(asset), BadPrice());
        require(amount > 0, InsufficientBalance());
        require(asset.transferFrom(msg.sender, address(this), amount), InsufficientBalance());
        balances[msg.sender] += amount;
    }

    function withdrawCollateral(address _asset, uint256 amount) external override {
        require(_asset == address(asset), BadPrice());
        require(freeCollateral(msg.sender, _asset) >= amount, InsufficientBalance());
        balances[msg.sender] -= amount;
        require(asset.transfer(msg.sender, amount), InsufficientBalance());
    }

    function collateralBalance(address account, address) external view override returns (uint256) {
        return balances[account];
    }

    function freeCollateral(address account, address) public view override returns (uint256) {
        uint256 accountLocked = locked[account];
        return balances[account] > accountLocked ? balances[account] - accountLocked : 0;
    }

    function openShort(uint256 marketId, uint256 collateral, uint256 sizeWad, uint256 minPriceWad)
        external
        override
        returns (uint256 positionId)
    {
        require(sizeWad > 0, ZeroSize());
        require(priceWad >= minPriceWad, BadPrice());
        if (automaticMargin && collateral == 0) {
            collateral = FullMath.mulDiv(sizeWad, priceWad, 10 ** (36 - collateralDecimals)) + 1;
        }
        uint256 appliedSize = _applied(sizeWad);
        require(appliedSize > 0, ZeroSize());
        uint256 appliedCollateral = collateral == 0 ? 0 : (collateral * appliedSize / sizeWad);
        require(freeCollateral(msg.sender, address(asset)) >= appliedCollateral, InsufficientBalance());

        positionId = nextPositionId++;
        positions[positionId] = Position({
            owner: msg.sender,
            marketId: marketId,
            collateral: appliedCollateral,
            sizeWad: appliedSize,
            openPriceWad: priceWad,
            open: true
        });
        allPositionIds.push(positionId);
        locked[msg.sender] += appliedCollateral;
        emit ShortOpened(positionId, msg.sender, marketId, appliedCollateral, appliedSize, priceWad);
    }

    function increaseShort(uint256 positionId, uint256 collateralDelta, uint256 sizeDeltaWad, uint256 minPriceWad)
        external
        override
    {
        Position storage pos = positions[positionId];
        require(pos.open, UnknownPosition());
        require(pos.owner == msg.sender, NotOwner());
        require(sizeDeltaWad > 0, ZeroSize());
        require(priceWad >= minPriceWad, BadPrice());

        uint256 appliedSize = _applied(sizeDeltaWad);
        require(appliedSize > 0, ZeroSize());
        uint256 appliedCollateral = collateralDelta == 0 ? 0 : (collateralDelta * appliedSize / sizeDeltaWad);
        require(freeCollateral(msg.sender, address(asset)) >= appliedCollateral, InsufficientBalance());

        pos.openPriceWad = (pos.sizeWad * pos.openPriceWad + appliedSize * priceWad) / (pos.sizeWad + appliedSize);
        pos.sizeWad += appliedSize;
        pos.collateral += appliedCollateral;
        locked[msg.sender] += appliedCollateral;
        emit ShortIncreased(positionId, appliedCollateral, appliedSize, priceWad);
    }

    function decreaseShort(uint256 positionId, uint256 collateralDelta, uint256 sizeDeltaWad, uint256 maxPriceWad)
        external
        override
    {
        Position storage pos = positions[positionId];
        require(pos.open, UnknownPosition());
        require(pos.owner == msg.sender, NotOwner());
        require(priceWad <= maxPriceWad, BadPrice());
        uint256 appliedSize = _applied(sizeDeltaWad);
        require(appliedSize > 0, ZeroSize());
        require(appliedSize <= pos.sizeWad, TooMuchSize());

        uint256 release = pos.collateral * appliedSize / pos.sizeWad;
        if (collateralDelta > 0) {
            require(freeCollateral(msg.sender, address(asset)) >= collateralDelta, InsufficientBalance());
            locked[msg.sender] += collateralDelta;
            pos.collateral += collateralDelta;
            release = pos.collateral * appliedSize / pos.sizeWad;
        }
        int256 pnl = _pnlWad(pos.openPriceWad, priceWad, appliedSize);
        pos.sizeWad -= appliedSize;
        pos.collateral -= release;
        locked[msg.sender] -= release;
        balances[msg.sender] += release + _netPnl(release, _pnlToCollateralUnits(pnl));
        emit ShortDecreased(positionId, release, appliedSize, pnl);
    }

    function closeShort(uint256 positionId, uint256 maxPriceWad) external override {
        Position storage pos = positions[positionId];
        require(pos.open, UnknownPosition());
        require(pos.owner == msg.sender, NotOwner());
        require(priceWad <= maxPriceWad, BadPrice());

        int256 pnl = _pnlWad(pos.openPriceWad, priceWad, pos.sizeWad);
        uint256 release = pos.collateral;
        pos.open = false;
        pos.sizeWad = 0;
        pos.collateral = 0;
        locked[msg.sender] -= release;
        balances[msg.sender] += release + _netPnl(release, _pnlToCollateralUnits(pnl));
        emit ShortClosed(positionId, release, pnl);
    }

    function positionExists(uint256 positionId) external view override returns (bool) {
        return positions[positionId].open;
    }

    function positionSizeWad(uint256 positionId) external view override returns (uint256) {
        return positions[positionId].sizeWad;
    }

    function positionCollateral(uint256 positionId) external view override returns (uint256) {
        return positions[positionId].collateral;
    }

    function marginRatioWad(uint256 positionId) external view override returns (uint256) {
        Position storage pos = positions[positionId];
        if (!pos.open || pos.sizeWad == 0) return type(uint256).max;
        uint256 notional = FullMath.mulDiv(pos.sizeWad, priceWad, 1e18);
        if (notional == 0) return type(uint256).max;
        uint256 collateralWad = ExposureMath.toWad(pos.collateral, collateralDecimals);
        return FullMath.mulDiv(collateralWad, 1e18, notional);
    }

    function ownedPositionCount(address account) external view override returns (uint256) {
        uint256 count;
        uint256 len = allPositionIds.length;
        for (uint256 i; i < len; ++i) {
            uint256 id = allPositionIds[i];
            if (positions[id].open && positions[id].owner == account) ++count;
        }
        return count;
    }

    function ownedPositionIdAt(address account, uint256 index) external view override returns (uint256) {
        uint256 seen;
        uint256 len = allPositionIds.length;
        for (uint256 i; i < len; ++i) {
            uint256 id = allPositionIds[i];
            if (positions[id].open && positions[id].owner == account) {
                if (seen == index) return id;
                ++seen;
            }
        }
        revert UnknownPosition();
    }

    // --- helpers ----------------------------------------------------------

    function _applied(uint256 requested) internal view returns (uint256) {
        return requested * fillFractionBps / 10_000;
    }

    /// @dev Short P&L: profit when the close price is below the open price.
    function _pnlWad(uint256 openPrice, uint256 closePrice, uint256 sizeWad) internal pure returns (int256) {
        int256 diff = int256(openPrice) - int256(closePrice);
        return diff * int256(sizeWad) / 1e18;
    }

    function _pnlToCollateralUnits(int256 pnlWad) internal view returns (int256) {
        if (pnlWad == 0) return 0;
        if (collateralDecimals == 18) return pnlWad;
        if (collateralDecimals < 18) return pnlWad / int256(10 ** (18 - collateralDecimals));
        return pnlWad * int256(10 ** (collateralDecimals - 18));
    }

    function _netPnl(uint256 available, int256 pnl) internal pure returns (uint256) {
        if (pnl >= 0) return uint256(pnl);
        uint256 loss = uint256(-pnl);
        return available > loss ? available - loss : 0;
    }
}
