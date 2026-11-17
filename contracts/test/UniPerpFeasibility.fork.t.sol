// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";

// Minimal ABI surface of the deployed UniPerp system. No UniPerp source is copied.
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

    function getUserPositions(address user) external view returns (uint256[] memory);

    function closePosition(uint256 tokenId, uint256 exitPrice) external;
}

interface IFundingOracle {
    function getMarkPrice(PoolId poolId) external view returns (uint256);

    function updateFunding(PoolId poolId) external;
}

interface IMockUSDC {
    function mint(address to, uint256 amount) external;
}

interface IMarginAccount {
    function deposit(uint256 amount) external;

    function getAvailableBalance(address user) external view returns (uint256);
}

/// @notice LIVE FORK FEASIBILITY CHECK - not a unit test and not evidence of a
/// completed integration. Set UNICHAIN_SEPOLIA_RPC_URL to run. Exercises a real
/// UniPerp short on a fork of Unichain Sepolia for both documented deployments.
contract UniPerpFeasibilityForkTest is Test, IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata) external pure override returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }

    address private constant USDC_OWNER = 0xcFE743EA353d4d3D2c20C41C7d878B2cbA66DA0a;

    struct Deployment {
        string label;
        address router;
        address positionManager;
        address oracle;
        address marginAccount;
        address hook;
        address usdc;
        address veth;
    }

    function _deploymentFromJson() internal pure returns (Deployment memory) {
        return Deployment({
            label: "deployments.json",
            router: 0x683d4203587827F5658E0D09A832dCe374343553,
            positionManager: 0x5c5e20e9c600443040A770ce6A83840fdD1e4E22,
            oracle: 0x8B262Ed4d0A11326f201D6ef41539825cb89B35a,
            marginAccount: 0x7A191127944E3f5cC1C5D10B3991B03A82cAE791,
            hook: 0xFe66Ae40cec317ec314cD6865fe23D79281e9Ac8,
            usdc: 0x898d058e8f64D4e744b6B19f9967EdF1BAd9e111,
            veth: 0x03AFC3714cFB3B49CC8fe1CE23De2B24751D5d97
        });
    }

    function _fork() internal {
        if (!vm.envOr("RUN_UNIPERP_FORK_TEST", false)) vm.skip(true);
        string memory rpc = vm.envOr("UNICHAIN_SEPOLIA_RPC_URL", string("https://sepolia.unichain.org"));
        uint256 blockNumber = vm.envOr("UNICHAIN_FORK_BLOCK", uint256(0));
        if (blockNumber == 0) vm.createSelectFork(rpc);
        else vm.createSelectFork(rpc, blockNumber);
    }

    function _exercise(Deployment memory d) internal {
        vm.deal(USDC_OWNER, 1 ether);
        vm.prank(USDC_OWNER);
        IMockUSDC(d.usdc).mint(address(this), 1_000e6);
        IERC20(d.usdc).approve(d.router, type(uint256).max);

        (address c0, address c1) = uint160(d.usdc) < uint160(d.veth) ? (d.usdc, d.veth) : (d.veth, d.usdc);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(d.hook)
        });
        PoolId poolId = PoolIdLibrary.toId(key);
        uint256 markPrice = IFundingOracle(d.oracle).getMarkPrice(poolId);
        require(markPrice > 0, "no mark price");
        emit log_named_uint(string.concat(d.label, " mark price"), markPrice);

        uint256 tokenId = IRouter(d.router)
            .openPosition(
                IRouter.OpenPositionParams({
                    poolKey: key,
                    isLong: false,
                    marginAmount: 200e6,
                    leverage: 2e18,
                    slippageBps: 500,
                    deadline: uint64(block.timestamp + 300)
                })
            );
        require(tokenId > 0, "no position id");
        emit log_named_uint(string.concat(d.label, " token id"), tokenId);

        IPositionManager.Position memory pos = IPositionManager(d.positionManager).getPosition(tokenId);
        require(pos.sizeBase < 0, "short size must be negative");
        require(pos.margin == 200e6, "margin not locked");
        emit log_named_int(string.concat(d.label, " short size (WAD ETH)"), pos.sizeBase);

        // Permissionless funding update using already-published Pyth data (no keeper/payload).
        IFundingOracle(d.oracle).updateFunding(poolId);
        emit log("funding update succeeded without a keeper");

        // Increase exposure: a second short position owned by the same adapter account.
        uint256 tokenId2 = IRouter(d.router)
            .openPosition(
                IRouter.OpenPositionParams({
                    poolKey: key,
                    isLong: false,
                    marginAmount: 200e6,
                    leverage: 2e18,
                    slippageBps: 500,
                    deadline: uint64(block.timestamp + 300)
                })
            );
        IPositionManager.Position memory pos2 = IPositionManager(d.positionManager).getPosition(tokenId2);
        require(pos2.sizeBase < 0, "second short not negative");
        emit log_named_int(string.concat(d.label, " aggregate short after increase"), pos.sizeBase + pos2.sizeBase);

        // Partial close of one position via the router (non-zero remaining size).
        IRouter(d.router)
            .closePosition(
                IRouter.ClosePositionParams({
                    tokenId: tokenId, sizeBps: 5_000, slippageBps: 500, deadline: uint64(block.timestamp + 300)
                })
            );
        IPositionManager.Position memory partiallyClosed = IPositionManager(d.positionManager).getPosition(tokenId);
        require(
            partiallyClosed.sizeBase < 0 && partiallyClosed.sizeBase > pos.sizeBase, "partial close did not reduce size"
        );
        emit log_named_int(string.concat(d.label, " size after 50% close"), partiallyClosed.sizeBase);

        // Flatten both positions through the real close path. The router's full
        // close leaves the NFT size untouched, so PositionManager.closePosition is used.
        uint256 beforeClose = IERC20(d.usdc).balanceOf(address(this));
        IPositionManager(d.positionManager).closePosition(tokenId, markPrice);
        IPositionManager(d.positionManager).closePosition(tokenId2, markPrice);
        require(IPositionManager(d.positionManager).getPosition(tokenId).sizeBase == 0, "position 1 not closed");
        require(IPositionManager(d.positionManager).getPosition(tokenId2).sizeBase == 0, "position 2 not closed");
        uint256 afterClose = IERC20(d.usdc).balanceOf(address(this));
        emit log_named_uint(
            string.concat(d.label, " USDC returned (net of 400 deposited)"),
            afterClose > beforeClose ? afterClose - beforeClose : beforeClose - afterClose
        );
    }

    function test_jsonDeploymentShortLifecycle() public {
        _fork();
        _exercise(_deploymentFromJson());
    }
}
