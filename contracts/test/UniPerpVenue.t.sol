// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {UniPerpVenue} from "../src/UniPerpVenue.sol";
import {IRouter, IRouterView, IPositionManager, IMarginAccount, IOracle} from "../src/UniPerpVenue.sol";

contract MockRouter is IRouter, IRouterView {
    uint256 public nextId = 1;
    uint256[] public ids;
    uint256 public lastMargin;
    uint256 public lastSizeBps;
    uint16 public lastSlippage;
    bool public lastIsLong;

    function openPosition(OpenPositionParams calldata params) external override returns (uint256 tokenId) {
        lastMargin = params.marginAmount;
        lastSlippage = uint16(params.slippageBps);
        lastIsLong = params.isLong;
        tokenId = nextId++;
        ids.push(tokenId);
    }

    function closePosition(ClosePositionParams calldata params) external override {
        lastSizeBps = uint32(params.sizeBps);
    }

    function getUserPositions(address) external view override returns (uint256[] memory) {
        return ids;
    }
}

contract MockPM is IPositionManager, IRouterView {
    mapping(uint256 => Position) internal positions;
    uint256[] internal ids;
    uint256 public lastClosePrice;

    function setPosition(uint256 id, int256 size, uint96 margin) external {
        if (positions[id].sizeBase == 0) ids.push(id);
        positions[id] = Position({
            owner: address(this),
            margin: margin,
            marketId: bytes32(uint256(7)),
            sizeBase: size,
            entryPrice: 2_000e18,
            lastFundingIndex: 0,
            openedAt: uint64(block.timestamp),
            fundingPaid: 0
        });
    }

    function getPosition(uint256 tokenId) external view override returns (Position memory) {
        return positions[tokenId];
    }

    function getUserPositions(address) external view override returns (uint256[] memory) {
        return ids;
    }

    function closePosition(uint256 tokenId, uint256 exitPrice) external override {
        lastClosePrice = exitPrice;
        delete positions[tokenId].sizeBase;
    }
}

contract MockMargin is IMarginAccount {
    IERC20 public immutable token;
    uint256 public available;
    uint256 public withdrawn;

    constructor(address token_) {
        token = IERC20(token_);
    }

    function setAvailable(uint256 value) external {
        available = value;
    }

    function getAvailableBalance(address) external view override returns (uint256) {
        return available;
    }

    function withdraw(uint256 amount) external override {
        withdrawn += amount;
        available -= amount;
        token.transfer(msg.sender, amount);
    }
}

contract MockOracle is IOracle {
    uint256 public price = 2_000e18;

    function setPrice(uint256 value) external {
        price = value;
    }

    function getMarkPrice(PoolId) external view override returns (uint256) {
        return price;
    }
}

contract UniPerpVenueTest is Test {
    MockERC20 internal usdc;
    MockRouter internal router;
    MockPM internal pm;
    MockMargin internal margin;
    MockOracle internal oracle;
    UniPerpVenue internal venue;
    PoolKey internal key;

    address internal constant CTRL = address(0xC0FFEE);

    function setUp() public {
        usdc = new MockERC20("USDC", "USDC", 6, 0);
        router = new MockRouter();
        pm = new MockPM();
        margin = new MockMargin(address(usdc));
        usdc.mint(address(margin), 1_000_000e6);
        oracle = new MockOracle();
        usdc.mint(CTRL, 1_000_000e6);
        vm.prank(CTRL);
        usdc.approve(address(venue), type(uint256).max);

        key = PoolKey({
            currency0: Currency.wrap(address(usdc)),
            currency1: Currency.wrap(address(0xBEEF)),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(0xCAFE))
        });
        venue = new UniPerpVenue(
            address(usdc), address(router), address(pm), address(margin), address(oracle), CTRL, CTRL, key, 1e18
        );
        vm.prank(CTRL);
        usdc.approve(address(venue), type(uint256).max);
    }

    function _marketId() internal view returns (uint256) {
        return uint256(PoolId.unwrap(key.toId()));
    }

    function test_onERC721Received() public {
        assertEq(venue.onERC721Received(address(0), address(0), 1, ""), IERC721Receiver.onERC721Received.selector);
    }

    function test_collateralCustody() public {
        vm.prank(CTRL);
        venue.depositCollateral(address(usdc), 1_000e6);
        assertEq(venue.collateralBalance(address(0), address(usdc)), 1_000e6);
        assertEq(venue.freeCollateral(CTRL, address(usdc)), 1_000e6);
        assertEq(venue.freeCollateral(address(0xBAD), address(usdc)), 0);

        margin.setAvailable(500e6);
        assertEq(venue.freeCollateral(CTRL, address(usdc)), 1_500e6);

        vm.expectRevert(UniPerpVenue.Unauthorized.selector);
        venue.depositCollateral(address(usdc), 1);
    }

    function test_withdrawCollateralUsesFreeBalance() public {
        vm.prank(CTRL);
        venue.depositCollateral(address(usdc), 400e6);
        margin.setAvailable(600e6);
        vm.prank(CTRL);
        venue.withdrawCollateral(address(usdc), 900e6);
        assertEq(margin.withdrawn(), 500e6);
        assertEq(usdc.balanceOf(CTRL), 1_000_000e6 - 400e6 + 900e6);
    }

    function test_withdrawBlockedWithLivePositions() public {
        vm.prank(CTRL);
        venue.depositCollateral(address(usdc), 100e6);
        pm.setPosition(1, -1e18, 100e6);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.PositionsOpen.selector);
        venue.withdrawCollateral(address(usdc), 50e6);
    }

    function test_setControllerOnce() public {
        vm.expectRevert(UniPerpVenue.Unauthorized.selector);
        venue.setController(address(0xBAD));
    }

    function test_openAndIncreaseShort() public {
        vm.prank(CTRL);
        uint256 id = venue.openShort(_marketId(), 0, 1e18, 1_900e18);
        assertEq(id, 1);
        assertFalse(router.lastIsLong());
        assertEq(router.lastMargin(), 2_000e6, "1e18 * 2000e18 / 1e30 = 2000 USDC");
        assertTrue(router.lastSlippage() > 0);

        vm.prank(CTRL);
        venue.increaseShort(1, 0, 0.5e18, 1_900e18);
        assertEq(router.lastMargin(), 1_000e6);
    }

    function test_openShortRejectsBadInputs() public {
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadMarket.selector);
        venue.openShort(999, 0, 1e18, 1_900e18);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadPrice.selector);
        venue.openShort(_marketId(), 0, 0, 1_900e18);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadPrice.selector);
        venue.openShort(_marketId(), 0, 1e18, 2_100e18);

        oracle.setPrice(10_000e18);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadSlippage.selector);
        venue.openShort(_marketId(), 0, 1e18, 1e18);
    }

    function test_increaseRejectsZeroAndBadPrice() public {
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadPrice.selector);
        venue.increaseShort(1, 0, 0, 1_900e18);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadPrice.selector);
        venue.increaseShort(1, 0, 1e18, 2_100e18);
    }

    function test_decreaseAndClose() public {
        pm.setPosition(1, -2e18, 400e6);
        vm.prank(CTRL);
        venue.decreaseShort(1, 0, 0.5e18, 2_100e18);
        assertEq(router.lastSizeBps(), 2_500);

        vm.prank(CTRL);
        venue.decreaseShort(1, 0, 2e18, 2_100e18);
        assertEq(router.lastSizeBps(), 10_000);

        vm.prank(CTRL);
        venue.closeShort(1, 2_100e18);
        assertEq(pm.lastClosePrice(), 2_000e18);
    }

    function test_decreaseRejectsBadInputs() public {
        pm.setPosition(1, -2e18, 400e6);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadPrice.selector);
        venue.decreaseShort(1, 0, 1e18, 1_000e18);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadSize.selector);
        venue.decreaseShort(1, 0, 0, 2_100e18);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadSize.selector);
        venue.decreaseShort(1, 0, 3e18, 2_100e18);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadPrice.selector);
        venue.closeShort(1, 1_000e18);
    }

    function test_positionViews() public {
        pm.setPosition(1, -2e18, 400e6);
        pm.setPosition(2, 1e18, 300e6);
        pm.setPosition(3, 0, 0);
        assertEq(venue.positionExists(1), true);
        assertEq(venue.positionExists(3), false);
        assertEq(venue.positionSizeWad(1), 2e18);
        assertEq(venue.positionCollateral(1), 400e6);
        assertEq(venue.marginRatioWad(1), 0.1e18, "400 USDC / 4000 USDC notional");
        assertEq(venue.marginRatioWad(3), type(uint256).max);
        assertEq(venue.ownedPositionCount(address(0)), 2);
        assertEq(venue.ownedPositionIdAt(address(0), 1), 2);
        vm.expectRevert(UniPerpVenue.BadSize.selector);
        venue.ownedPositionIdAt(address(0), 2);
    }

    function test_zeroMarkAndZeroNotionalViews() public {
        oracle.setPrice(0);
        vm.prank(CTRL);
        vm.expectRevert(UniPerpVenue.BadPrice.selector);
        venue.closeShort(1, type(uint256).max);
        oracle.setPrice(1);
        pm.setPosition(1, -1, 1e6);
        assertEq(venue.marginRatioWad(1), type(uint256).max, "zero notional");
    }

    function test_onlyControllerExecution() public {
        vm.expectRevert(UniPerpVenue.Unauthorized.selector);
        venue.openShort(_marketId(), 0, 1e18, 1_900e18);
        vm.expectRevert(UniPerpVenue.Unauthorized.selector);
        venue.increaseShort(1, 0, 1e18, 1_900e18);
        vm.expectRevert(UniPerpVenue.Unauthorized.selector);
        venue.decreaseShort(1, 0, 1e18, 2_100e18);
        vm.expectRevert(UniPerpVenue.Unauthorized.selector);
        venue.closeShort(1, type(uint256).max);
        vm.expectRevert(UniPerpVenue.Unauthorized.selector);
        venue.withdrawCollateral(address(usdc), 1);
    }
}
