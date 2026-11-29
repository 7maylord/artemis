// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {UniPerpVenue} from "../src/UniPerpVenue.sol";
import {UniPerpHedgeAdapter} from "../src/UniPerpHedgeAdapter.sol";
import {UniPerpPriceSource} from "../src/uniperp/UniPerpPriceSource.sol";

interface IMockUSDC {
    function mint(address to, uint256 amount) external;
}

interface IFundingOracle {
    function getMarkPrice(PoolId poolId) external view returns (uint256);
    function getMarketPythPrice(PoolId poolId) external view returns (uint256 price, uint256 publishTime);

    function updateFunding(PoolId poolId) external;
}

/// @notice LIVE FORK FEASIBILITY CHECK - not a unit test and not live evidence.
/// Exercises OUR UniPerpHedgeAdapter + UniPerpVenue against live Unichain Sepolia
/// state. Set RUN_UNIPERP_FORK_TEST=true to run; skipped by default.
contract UniPerpFeasibilityForkTest is Test {
    address private constant USDC_OWNER = 0xcFE743EA353d4d3D2c20C41C7d878B2cbA66DA0a;
    // Match DeployArtemis: a 2x test position can fall below the venue's
    // minimum margin even when the deployed 1x strategy is valid.
    uint256 private constant LEVERAGE = 1e18;

    struct Deployment {
        address router;
        address positionManager;
        address marginAccount;
        address oracle;
        address hook;
        address usdc;
        address veth;
    }

    function _deployment() internal view returns (Deployment memory) {
        // deployments.json / examples/contracts.ts set (the README set is broken).
        // Defaults are the upstream deployment; env overrides allow the
        // Artemis-owned deployment to be verified with the same test.
        return Deployment({
            router: vm.envOr("UNIPERP_ROUTER", address(0x683d4203587827F5658E0D09A832dCe374343553)),
            positionManager: vm.envOr("UNIPERP_PM", address(0x5c5e20e9c600443040A770ce6A83840fdD1e4E22)),
            marginAccount: vm.envOr("UNIPERP_MARGIN", address(0x7A191127944E3f5cC1C5D10B3991B03A82cAE791)),
            oracle: vm.envOr("UNIPERP_ORACLE", address(0x8B262Ed4d0A11326f201D6ef41539825cb89B35a)),
            hook: vm.envOr("UNIPERP_HOOK", address(0xFe66Ae40cec317ec314cD6865fe23D79281e9Ac8)),
            usdc: vm.envOr("UNIPERP_USDC", address(0x898d058e8f64D4e744b6B19f9967EdF1BAd9e111)),
            veth: vm.envOr("UNIPERP_VETH", address(0x03AFC3714cFB3B49CC8fe1CE23De2B24751D5d97))
        });
    }

    function _fork() internal {
        if (!vm.envOr("RUN_UNIPERP_FORK_TEST", false)) vm.skip(true);
        string memory rpc = vm.envOr("UNICHAIN_SEPOLIA_RPC_URL", string("https://sepolia.unichain.org"));
        uint256 blockNumber = vm.envOr("UNICHAIN_FORK_BLOCK", uint256(0));
        if (blockNumber == 0) vm.createSelectFork(rpc);
        else vm.createSelectFork(rpc, blockNumber);
    }

    function _request(UniPerpHedgeAdapter adapter, uint256 mark, int256 target) internal returns (uint64 id) {
        return adapter.requestExposure(1, target, 0, mark, 100, uint64(block.timestamp + 300));
    }

    function test_adapterShortLifecycleOnLiveFork() public {
        _fork();
        Deployment memory d = _deployment();

        vm.prank(USDC_OWNER);
        IMockUSDC(d.usdc).mint(address(this), 10_000e6);

        (address c0, address c1) = uint160(d.usdc) < uint160(d.veth) ? (d.usdc, d.veth) : (d.veth, d.usdc);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(d.hook)
        });
        PoolId poolId = PoolIdLibrary.toId(key);
        uint256 mark = IFundingOracle(d.oracle).getMarkPrice(poolId);
        require(mark > 0, "no mark price");
        address feed = vm.envAddress("CHAINLINK_ETH_USD");
        UniPerpPriceSource priceSource = new UniPerpPriceSource(d.oracle, PoolId.unwrap(poolId), feed);
        (uint256 executionPrice, uint64 publishTime) = priceSource.latestPriceWad();
        require(executionPrice == mark && publishTime > 0 && publishTime <= block.timestamp, "invalid execution price");
        require(block.timestamp - publishTime <= 24 hours, "Chainlink price too old for testnet callback");
        emit log_named_uint("mark price (WAD)", mark);
        emit log_named_uint("Chainlink-backed execution price (WAD)", executionPrice);

        // Wire: venue initially owned/controlled by this test, then handed to adapter.
        UniPerpVenue venue = new UniPerpVenue(
            d.usdc, d.router, d.positionManager, d.marginAccount, d.oracle, address(this), address(this), key, LEVERAGE
        );
        UniPerpHedgeAdapter adapter = new UniPerpHedgeAdapter(
            d.usdc, address(venue), uint256(PoolId.unwrap(poolId)), address(this), address(this), address(this)
        );
        venue.setController(address(adapter));
        IERC20(d.usdc).approve(address(adapter), type(uint256).max);
        adapter.depositCollateral(1_000e6);

        // Open ~0.1 ETH short.
        uint64 id1 = _request(adapter, mark, -0.1e18);
        adapter.fulfill(id1);
        emit log_named_int("confirmed after open", adapter.confirmedExposureWad());
        require(adapter.confirmedExposureWad() < 0, "short not confirmed");

        // Permissionless funding update using the configured on-chain sources.
        IFundingOracle(d.oracle).updateFunding(poolId);
        emit log("permissionless funding update succeeded");

        // Increase to ~0.2 ETH via a second position.
        uint64 id2 = _request(adapter, mark, -0.2e18);
        adapter.fulfill(id2);
        emit log_named_int("confirmed after increase", adapter.confirmedExposureWad());
        require(adapter.confirmedExposureWad() < -0.19e18, "increase failed");

        // Partial close back to ~0.1 ETH.
        uint64 id3 = _request(adapter, mark, -0.1e18);
        adapter.fulfill(id3);
        emit log_named_int("confirmed after partial close", adapter.confirmedExposureWad());
        require(adapter.confirmedExposureWad() > -0.11e18, "partial close failed");

        // Full flatten to zero and recover collateral.
        uint64 id4 = _request(adapter, mark, 0);
        adapter.fulfill(id4);
        require(adapter.confirmedExposureWad() == 0, "not flat");
        uint256 beforeWithdraw = IERC20(d.usdc).balanceOf(address(this));
        adapter.withdrawCollateral(1_000e6);
        emit log_named_uint(
            "collateral returned",
            IERC20(d.usdc).balanceOf(address(this)) > beforeWithdraw
                ? IERC20(d.usdc).balanceOf(address(this)) - beforeWithdraw
                : beforeWithdraw - IERC20(d.usdc).balanceOf(address(this))
        );
    }
}
