// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHedgeVenue} from "./interfaces/IHedgeVenue.sol";
import {ExposureMath} from "./libraries/ExposureMath.sol";

/// @title UniPerpVenue
/// @notice Real IHedgeVenue implementation for the UniPerp deployment on
/// Unichain Sepolia. Owns the ERC-721 positions and the liquid USDC used by
/// PerpsRouter, and reports actual venue state back to UniPerpHedgeAdapter.
/// @dev Position IDs are UniPerp ERC-721 token IDs. One instance must serve one
/// epoch: a full close unlocks every position's margin for the account.
contract UniPerpVenue is IHedgeVenue, IERC721Receiver {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;

    uint256 private constant BPS = 10_000;
    uint256 private constant MAX_SLIPPAGE_BPS = 2_000;
    uint256 private constant DEADLINE_WINDOW = 300;

    IERC20 public immutable USDC;
    address public immutable router;
    address public immutable positionManager;
    address public immutable marginAccount;
    address public immutable oracle;
    address public controller;
    address public immutable owner;
    PoolId public immutable poolId;
    uint256 public immutable leverageWad;

    error Unauthorized();
    error BadMarket();
    error BadPrice();
    error BadSize();
    error BadSlippage();
    error PositionsOpen();

    modifier onlyController() {
        if (msg.sender != controller) revert Unauthorized();
        _;
    }

    constructor(
        address usdc_,
        address router_,
        address positionManager_,
        address marginAccount_,
        address oracle_,
        address controller_,
        address owner_,
        PoolKey memory key_,
        uint256 leverageWad_
    ) {
        USDC = IERC20(usdc_);
        router = router_;
        positionManager = positionManager_;
        marginAccount = marginAccount_;
        oracle = oracle_;
        controller = controller_;
        owner = owner_;
        poolId = key_.toId();
        _key = key_;
        leverageWad = leverageWad_;
    }

    /// @notice One-time wiring: the adapter needs the venue address at construction
    /// while the venue must only accept instructions from that adapter.
    function setController(address controller_) external {
        if (msg.sender != owner || controller != owner) revert Unauthorized();
        controller = controller_;
    }

    function onERC721Received(address, address, uint256, bytes calldata) external pure override returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }

    // --- collateral (liquid USDC handed to PerpsRouter at execution) --------

    function depositCollateral(address asset, uint256 amount) external override onlyController {
        if (asset != address(USDC) || amount == 0) revert BadSize();
        USDC.safeTransferFrom(msg.sender, address(this), amount);
    }

    function withdrawCollateral(address asset, uint256 amount) external override onlyController {
        if (asset != address(USDC)) revert BadMarket();
        uint256[] memory ids = IRouterView(positionManager).getUserPositions(address(this));
        for (uint256 i; i < ids.length; ++i) {
            if (_sizeOf(ids[i]) != 0) revert PositionsOpen();
        }
        uint256 liquid = USDC.balanceOf(address(this));
        if (amount > liquid) {
            // Margin released by settled positions sits in MarginAccount free balance.
            IMarginAccount(marginAccount).withdraw(amount - liquid);
        }
        USDC.safeTransfer(msg.sender, amount);
    }

    function collateralBalance(address, address) external view override returns (uint256) {
        return USDC.balanceOf(address(this));
    }

    function freeCollateral(address account, address) public view override returns (uint256) {
        if (account != controller) return 0;
        return USDC.balanceOf(address(this)) + IMarginAccount(marginAccount).getAvailableBalance(address(this));
    }

    // --- execution ---------------------------------------------------------

    function openShort(uint256 marketId_, uint256, uint256 sizeWad_, uint256 minPriceWad_)
        external
        override
        onlyController
        returns (uint256 positionId)
    {
        _checkMarket(marketId_);
        uint256 mark = _mark();
        if (sizeWad_ == 0 || mark < minPriceWad_) revert BadPrice();

        uint256 margin = _marginForSize(sizeWad_, mark);
        uint256 slippage = (mark - minPriceWad_) * BPS / mark;
        if (slippage > MAX_SLIPPAGE_BPS) revert BadSlippage();
        if (slippage == 0) slippage = 1;

        USDC.forceApprove(router, margin);
        positionId = IRouter(router)
            .openPosition(
                IRouter.OpenPositionParams({
                    poolKey: key(),
                    isLong: false,
                    marginAmount: margin,
                    leverage: leverageWad,
                    slippageBps: slippage,
                    deadline: uint64(block.timestamp + DEADLINE_WINDOW)
                })
            );
    }

    function increaseShort(uint256, uint256, uint256 sizeDeltaWad, uint256 minPriceWad)
        external
        override
        onlyController
    {
        // UniPerp has no "increase existing position" call: a second short is opened.
        uint256 mark = _mark();
        if (sizeDeltaWad == 0 || mark < minPriceWad) revert BadPrice();
        uint256 margin = _marginForSize(sizeDeltaWad, mark);
        uint256 slippage = (mark - minPriceWad) * BPS / mark;
        if (slippage > MAX_SLIPPAGE_BPS) revert BadSlippage();
        if (slippage == 0) slippage = 1;
        USDC.forceApprove(router, margin);
        IRouter(router)
            .openPosition(
                IRouter.OpenPositionParams({
                    poolKey: key(),
                    isLong: false,
                    marginAmount: margin,
                    leverage: leverageWad,
                    slippageBps: slippage,
                    deadline: uint64(block.timestamp + DEADLINE_WINDOW)
                })
            );
    }

    function decreaseShort(uint256 positionId, uint256, uint256 sizeDeltaWad, uint256 maxPriceWad)
        external
        override
        onlyController
    {
        uint256 mark = _mark();
        if (mark > maxPriceWad) revert BadPrice();
        uint256 currentSize = _sizeOf(positionId);
        if (sizeDeltaWad == 0 || sizeDeltaWad > currentSize) revert BadSize();

        // Round bps up so at least the requested size is reduced.
        uint256 sizeBps = (sizeDeltaWad * BPS + currentSize - 1) / currentSize;
        if (sizeBps >= BPS) {
            IRouter(router)
                .closePosition(
                    IRouter.ClosePositionParams({
                        tokenId: positionId,
                        sizeBps: BPS,
                        slippageBps: MAX_SLIPPAGE_BPS,
                        deadline: uint64(block.timestamp + DEADLINE_WINDOW)
                    })
                );
        } else {
            IRouter(router)
                .closePosition(
                    IRouter.ClosePositionParams({
                        tokenId: positionId,
                        sizeBps: sizeBps,
                        slippageBps: MAX_SLIPPAGE_BPS,
                        deadline: uint64(block.timestamp + DEADLINE_WINDOW)
                    })
                );
        }
    }

    function closeShort(uint256 positionId, uint256 maxPriceWad) external override onlyController {
        uint256 mark = _mark();
        if (mark > maxPriceWad) revert BadPrice();
        // Router's 100% close leaves the NFT position size unchanged, so use the
        // real close path that settles P&L, unlocks margin and burns the NFT.
        IPositionManager(positionManager).closePosition(positionId, mark);
    }

    // --- venue state -------------------------------------------------------

    function positionExists(uint256 positionId) external view override returns (bool) {
        return _sizeOf(positionId) != 0;
    }

    function positionSizeWad(uint256 positionId) public view override returns (uint256) {
        return _sizeOf(positionId);
    }

    function positionCollateral(uint256 positionId) external view override returns (uint256) {
        return IPositionManager(positionManager).getPosition(positionId).margin;
    }

    function marginRatioWad(uint256 positionId) external view override returns (uint256) {
        uint256 size = _sizeOf(positionId);
        if (size == 0) return type(uint256).max;
        uint256 marginWad = ExposureMath.toWad(IPositionManager(positionManager).getPosition(positionId).margin, 6);
        uint256 notional = FullMath.mulDiv(size, _mark(), 1e18);
        if (notional == 0) return type(uint256).max;
        return FullMath.mulDiv(marginWad, 1e18, notional);
    }

    /// @dev UniPerp's close path removes the token from the PositionManager's
    /// bookkeeping rather than the owner's, so getUserPositions can contain
    /// burned IDs. Only positions with live size are reported.
    function ownedPositionCount(address) external view override returns (uint256) {
        uint256[] memory ids = IRouterView(positionManager).getUserPositions(address(this));
        uint256 count;
        for (uint256 i; i < ids.length; ++i) {
            if (_sizeOf(ids[i]) != 0) ++count;
        }
        return count;
    }

    function ownedPositionIdAt(address, uint256 index) external view override returns (uint256) {
        uint256[] memory ids = IRouterView(positionManager).getUserPositions(address(this));
        uint256 seen;
        for (uint256 i; i < ids.length; ++i) {
            if (_sizeOf(ids[i]) != 0) {
                if (seen == index) return ids[i];
                ++seen;
            }
        }
        revert BadSize();
    }

    // --- internals ---------------------------------------------------------

    function key() public view returns (PoolKey memory) {
        // Rebuild from stored immutable fields at call sites: the hook is encoded
        // in the pool id, so the key is reconstructed from config at construction.
        return _key;
    }

    PoolKey internal _key;

    function _checkMarket(uint256 marketId_) internal view {
        if (marketId_ != uint256(PoolId.unwrap(poolId))) revert BadMarket();
    }

    function _mark() internal view returns (uint256) {
        uint256 mark = IOracle(oracle).getMarkPrice(poolId);
        if (mark == 0) revert BadPrice();
        return mark;
    }

    /// @dev router: baseSize = marginAmount * 1e12 * leverage / markPrice
    function _marginForSize(uint256 sizeWad_, uint256 mark) internal view returns (uint256) {
        uint256 denominator = 1e12 * leverageWad;
        uint256 numerator = sizeWad_ * mark;
        return (numerator + denominator - 1) / denominator; // round up
    }

    function _sizeOf(uint256 positionId) internal view returns (uint256) {
        int256 size = IPositionManager(positionManager).getPosition(positionId).sizeBase;
        return size < 0 ? uint256(-size) : uint256(size);
    }
}

interface IRouter {
    struct OpenPositionParams {
        PoolKey poolKey;
        bool isLong;
        uint256 marginAmount;
        uint256 leverage;
        uint256 slippageBps;
        uint256 deadline;
    }

    struct ClosePositionParams {
        uint256 tokenId;
        uint256 sizeBps;
        uint256 slippageBps;
        uint256 deadline;
    }

    function openPosition(OpenPositionParams calldata params) external returns (uint256 tokenId);

    function closePosition(ClosePositionParams calldata params) external;
}

interface IRouterView {
    function getUserPositions(address user) external view returns (uint256[] memory);
}

interface IPositionManager {
    struct Position {
        address owner;
        uint96 margin;
        bytes32 marketId;
        int256 sizeBase;
        uint256 entryPrice;
        uint256 lastFundingIndex;
        uint64 openedAt;
        int256 fundingPaid;
    }

    function getPosition(uint256 tokenId) external view returns (Position memory);

    function closePosition(uint256 tokenId, uint256 exitPrice) external;
}

interface IMarginAccount {
    function getAvailableBalance(address user) external view returns (uint256);

    function withdraw(uint256 amount) external;
}

interface IOracle {
    function getMarkPrice(PoolId poolId) external view returns (uint256);
}
