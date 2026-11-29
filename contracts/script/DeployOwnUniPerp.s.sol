// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {HookMiner} from "v4-hooks-public/src/utils/HookMiner.sol";

import {MarginAccount} from "@uniperp/MarginAccount.sol";
import {InsuranceFund} from "@uniperp/InsuranceFund.sol";
import {FundingOracle} from "@uniperp/FundingOracle.sol";
import {PositionFactory} from "@uniperp/PositionFactory.sol";
import {PositionNFT} from "@uniperp/PositionNFT.sol";
import {MarketManager} from "@uniperp/MarketManager.sol";
import {PositionManager} from "@uniperp/PositionManagerV2.sol";
import {PerpsHook} from "@uniperp/PerpsHook.sol";
import {PerpsRouter} from "@uniperp/PerpsRouter.sol";
import {LiquidationEngine} from "@uniperp/LiquidationEngine.sol";
import {OpenMockUSDC} from "../src/uniperp/OpenMockUSDC.sol";
import {OpenMockVETH} from "../src/uniperp/OpenMockVETH.sol";
import {ChainlinkPriceAdapter} from "../src/uniperp/ChainlinkPriceAdapter.sol";

/// @notice Deploy an Artemis-owned UniPerp instance to Unichain Sepolia with
/// permissionless-mint test tokens and complete market setup in one run.
/// @dev Upstream: uniiPERP/uniperp @ 4bfe71b, MIT (c) 2023 saucepoint. Only the
/// mock tokens are Artemis-modified (public mint); venue logic is upstream.
contract DeployOwnUniPerpScript is Script {
    using PoolIdLibrary for PoolKey;

    address private constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    address private constant POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address private constant CHAINLINK_ETH_USD = 0xd9c93081210dFc33326B2af4C2c11848095E6a9a;
    // sqrt(2000 USDC/ETH in raw 6dp/18dp units) * 2^96 -> ~$2000 starting price.
    uint160 private constant START_SQRT_PRICE = 3_543_191_142_285_914_205_922_034;
    uint256 private constant INITIAL_INSURANCE = 50_000e6;
    // Testnet-only tolerance for the Unichain Sepolia Chainlink feed cadence.
    uint256 private constant CHAINLINK_MAX_AGE = 24 hours;

    OpenMockUSDC internal usdc;
    OpenMockVETH internal veth;
    MarginAccount internal margin;
    InsuranceFund internal insurance;
    FundingOracle internal oracle;
    PositionFactory internal factory;
    PositionNFT internal nft;
    MarketManager internal marketManager;
    PositionManager internal pm;
    PerpsHook internal hook;
    PerpsRouter internal router;
    LiquidationEngine internal liquidations;
    ChainlinkPriceAdapter internal priceAdapter;
    address internal deployer;
    bytes32 internal marketId;
    bytes32 internal hookSalt;
    uint160 internal hookFlags;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(pk);
        require(block.chainid == 1301, "wrong chain: expected Unichain Sepolia (1301)");
        vm.startBroadcast(pk);

        _deployCore();
        _deployHook();
        _deployPeriphery();
        _authorize();
        _setupMarket();
        _fundInsurance();

        vm.stopBroadcast();
        _report();
    }

    function _deployCore() internal {
        usdc = new OpenMockUSDC();
        veth = new OpenMockVETH();
        margin = new MarginAccount(address(usdc));
        insurance = new InsuranceFund(address(usdc));
        oracle = new FundingOracle(address(1));
    }

    function _deployHook() internal {
        factory = new PositionFactory(address(usdc), address(margin));
        nft = new PositionNFT();
        marketManager = new MarketManager();
        pm = new PositionManager(address(factory), address(nft), address(marketManager));
        factory.setPositionNFT(address(nft));
        nft.setFactory(address(factory));

        hookFlags = uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        bytes memory args = abi.encode(
            POOL_MANAGER, address(pm), address(factory), address(margin), address(oracle), address(usdc), deployer
        );
        (address hookAddress, bytes32 salt) =
            HookMiner.find(CREATE2_DEPLOYER, hookFlags, type(PerpsHook).creationCode, args);
        hookSalt = salt;
        bytes memory initCode = abi.encodePacked(type(PerpsHook).creationCode, args);
        (bool ok, bytes memory ret) = CREATE2_DEPLOYER.call(abi.encodePacked(salt, initCode));
        require(ok, "CREATE2 deploy failed");
        require(address(bytes20(ret)) == hookAddress, "hook address mismatch");
        hook = PerpsHook(hookAddress);
    }

    function _deployPeriphery() internal {
        router = new PerpsRouter(
            address(margin), address(pm), address(factory), address(oracle), POOL_MANAGER, address(usdc)
        );
        liquidations = new LiquidationEngine(
            address(pm), address(factory), address(margin), address(oracle), payable(address(insurance)), address(usdc)
        );
    }

    function _authorize() internal {
        margin.addAuthorizedContract(address(router));
        margin.addAuthorizedContract(address(pm));
        margin.addAuthorizedContract(address(factory));
        margin.addAuthorizedContract(address(hook));
        margin.addAuthorizedContract(address(liquidations));
        insurance.addAuthorizedContract(address(router));
        insurance.addAuthorizedContract(address(pm));
        insurance.addAuthorizedContract(address(hook));
        insurance.addAuthorizedContract(address(liquidations));
        marketManager.addKeyManager(deployer);
        factory.addKeyManager(deployer);
    }

    function _setupMarket() internal {
        (address c0, address c1) =
            address(usdc) < address(veth) ? (address(usdc), address(veth)) : (address(veth), address(usdc));
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        // afterInitialize on the mined hook creates the vAMM market state.
        IPoolManager(POOL_MANAGER).initialize(key, START_SQRT_PRICE);
        PoolId poolId = key.toId();
        marketId = PoolId.unwrap(poolId);
        oracle.addMarket(poolId, address(hook), bytes32(0));
        priceAdapter = new ChainlinkPriceAdapter(CHAINLINK_ETH_USD, CHAINLINK_MAX_AGE);
        oracle.addPriceSource(poolId, address(priceAdapter), 1e18, CHAINLINK_MAX_AGE);
        factory.addMarket(marketId, address(veth), address(usdc), address(hook));
        marketManager.addMarket(marketId, address(veth), address(usdc), address(hook));
    }

    function _fundInsurance() internal {
        usdc.mint(deployer, INITIAL_INSURANCE);
        usdc.approve(address(insurance), INITIAL_INSURANCE);
        insurance.deposit(INITIAL_INSURANCE);
    }

    function _report() internal view {
        console.log("USDC", address(usdc));
        console.log("VETH", address(veth));
        console.log("MarginAccount", address(margin));
        console.log("InsuranceFund", address(insurance));
        console.log("FundingOracle", address(oracle));
        console.log("ChainlinkPriceAdapter", address(priceAdapter));
        console.log("PositionFactory", address(factory));
        console.log("PositionNFT", address(nft));
        console.log("MarketManager", address(marketManager));
        console.log("PositionManager", address(pm));
        console.log("PerpsHook", address(hook));
        console.log("PerpsRouter", address(router));
        console.log("LiquidationEngine", address(liquidations));
        console.log("PoolId", vm.toString(marketId));
        console.log("HookSalt", vm.toString(hookSalt));
        console.log("HookFlags", vm.toString(uint256(hookFlags)));
        console.log("Deployer", deployer);
    }
}
