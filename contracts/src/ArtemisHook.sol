// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "v4-hooks-public/src/base/BaseHook.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IExposureStateView} from "./interfaces/IArtemisInterfaces.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {ManagedPosition} from "./types/ArtemisTypes.sol";
import {ExposureMath} from "./libraries/ExposureMath.sol";

/// @title ArtemisHook
/// @notice Emits bounded, absolute-target hedge signals on swaps in the managed
/// pool. The hook NEVER calls a venue: it only reads pool state from StateView and
/// computes the managed LP position's ETH exposure. Drift band, cooldown and an
/// outstanding-request latch prevent overtrading while preserving the latest
/// desired target until the controller acknowledges completion.
contract ArtemisHook is BaseHook {
    uint256 private constant BPS = 10_000;
    uint64 private constant MAX_COOLDOWN = 1 days;

    /// @notice Parameters fixed at epoch arm; later owner changes cannot weaken
    /// coverage for an epoch that is already active.
    struct EpochParams {
        uint256 hedgeRatioBps;
        uint256 driftBandBps;
        uint256 criticalDriftBps;
        uint64 cooldownSeconds;
    }

    IExposureStateView public immutable stateView;
    address public controller;
    address public immutable owner;

    bool public active;
    uint64 public epochId;
    ManagedPosition public managed;

    // Templates for future epochs. Active epochs read epochParams[epochId].
    uint256 public hedgeRatioBps = 6_500;
    uint256 public driftBandBps = 200;
    uint256 public criticalDriftBps = 2_000;
    uint64 public cooldownSeconds = 60;

    mapping(uint64 => EpochParams) public epochParams;

    uint64 public lastSignalTime;
    uint64 public lastRetryTime;
    int256 public lastSignaledTarget;
    int256 public latestDesiredTarget;
    bool public requestOutstanding;
    uint64 public nextRequestId = 1;
    address public acknowledger;

    event HedgeTargetSet(
        uint64 indexed epochId,
        uint64 indexed requestId,
        int256 targetWad,
        uint256 ethExposureWad,
        uint256 priceWad,
        uint160 sqrtPriceX96,
        uint64 timestamp,
        bool criticalDrift,
        uint256 unhedgedWad
    );
    event ManagedPositionArmed(uint64 indexed epochId, ManagedPosition position, uint256 hedgeRatioBps);
    event Disarmed(uint64 indexed epochId);
    event RequestAcknowledged(uint64 indexed requestId);
    event AcknowledgerSet(address acknowledger);
    event ControllerSet(address controller);
    event ParamsSet(uint256 hedgeRatioBps, uint256 driftBandBps, uint256 criticalDriftBps, uint64 cooldownSeconds);

    error Unauthorized();
    error BadParams();
    error NoRequestOutstanding();
    error WrongSignal();

    modifier onlyController() {
        if (msg.sender != controller) revert Unauthorized();
        _;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    constructor(IPoolManager _manager, IExposureStateView _stateView, address _controller, address _owner)
        BaseHook(_manager)
    {
        stateView = _stateView;
        controller = _controller;
        owner = _owner;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory permissions) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: false,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: false,
            afterSwap: true,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    // --- controller / owner API -------------------------------------------

    function armEpoch(uint64 _epochId, ManagedPosition calldata position, uint256 _hedgeRatioBps)
        external
        onlyController
    {
        if (_hedgeRatioBps > BPS || _hedgeRatioBps > BPS) revert BadParams();
        epochParams[_epochId] = EpochParams({
            hedgeRatioBps: _hedgeRatioBps,
            driftBandBps: driftBandBps,
            criticalDriftBps: criticalDriftBps,
            cooldownSeconds: cooldownSeconds
        });
        epochId = _epochId;
        managed = position;
        hedgeRatioBps = _hedgeRatioBps;
        active = true;
        lastSignalTime = 0;
        lastSignaledTarget = 0;
        latestDesiredTarget = 0;
        requestOutstanding = false;
        emit ManagedPositionArmed(_epochId, position, _hedgeRatioBps);
    }

    function disarm() external onlyController {
        active = false;
        requestOutstanding = false;
        emit Disarmed(epochId);
    }

    /// @notice One-time controller wiring (the vault needs the mined hook address).
    function setController(address _controller) external onlyOwner {
        if (controller != owner) revert Unauthorized();
        controller = _controller;
        emit ControllerSet(_controller);
    }

    function setAcknowledger(address _acknowledger) external onlyController {
        acknowledger = _acknowledger;
        emit AcknowledgerSet(_acknowledger);
    }

    /// @notice Called when the controller (or the authorized callback dispatcher)
    /// has confirmed/expired the outstanding request. The next swap can then emit
    /// a fresh target for the latest state.
    function acknowledge(uint64 requestId) external {
        if (msg.sender != controller && msg.sender != acknowledger) revert Unauthorized();
        if (!requestOutstanding) revert NoRequestOutstanding();
        if (requestId != nextRequestId - 1) revert WrongSignal();
        requestOutstanding = false;
        emit RequestAcknowledged(requestId);
    }

    /// @notice Cron recovery after a callback could not obtain a fresh venue
    /// price. Only the authenticated callback may retry; retrying is bounded so
    /// a broken oracle cannot create an unbounded callback bill.
    function retryLatestTarget() external {
        if (msg.sender != acknowledger) revert Unauthorized();
        if (!active || requestOutstanding || block.timestamp < lastRetryTime + 300) return;
        lastRetryTime = uint64(block.timestamp);
        (uint160 sqrtPriceX96,,,) = stateView.getSlot0(PoolId.wrap(managed.poolId));
        int256 exposure = ExposureMath.managedEthExposureWad(
            sqrtPriceX96,
            managed.tickLower,
            managed.tickUpper,
            managed.liquidity,
            managed.token0IsEth,
            managed.token0Decimals,
            managed.token1Decimals
        );
        uint256 priceWad = ExposureMath.priceWadFromSqrtPriceX96(
            sqrtPriceX96, managed.token0IsEth, managed.token0Decimals, managed.token1Decimals
        );
        if (priceWad == 0) return;
        EpochParams memory params = epochParams[epochId];
        int256 target = -(exposure * int256(params.hedgeRatioBps) / int256(BPS));
        latestDesiredTarget = target;
        _emitSignal(nextRequestId++, target, exposure, priceWad, sqrtPriceX96, false);
    }

    /// @notice Force a zero target on unwind, ignoring drift band and cooldown.
    function unwind() external onlyController {
        uint64 id = nextRequestId++;
        active = false;
        requestOutstanding = false;
        latestDesiredTarget = 0;
        lastSignaledTarget = 0;
        lastSignalTime = uint64(block.timestamp);
        emit HedgeTargetSet(epochId, id, 0, 0, 0, 0, uint64(block.timestamp), false, 0);
        emit Disarmed(epochId);
    }

    /// @notice Set templates for future epochs. Active epochs keep their snapshot.
    function setParams(
        uint256 _hedgeRatioBps,
        uint256 _driftBandBps,
        uint256 _criticalDriftBps,
        uint64 _cooldownSeconds
    ) external onlyOwner {
        if (_hedgeRatioBps > BPS || _driftBandBps > BPS) revert BadParams();
        if (_criticalDriftBps < _driftBandBps || _criticalDriftBps > BPS) revert BadParams();
        if (_cooldownSeconds > MAX_COOLDOWN) revert BadParams();
        hedgeRatioBps = _hedgeRatioBps;
        driftBandBps = _driftBandBps;
        criticalDriftBps = _criticalDriftBps;
        cooldownSeconds = _cooldownSeconds;
        emit ParamsSet(_hedgeRatioBps, _driftBandBps, _criticalDriftBps, _cooldownSeconds);
    }

    // --- hook -------------------------------------------------------------

    function _afterSwap(address, PoolKey calldata key, SwapParams calldata, BalanceDelta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        if (active && PoolId.unwrap(key.toId()) == managed.poolId) {
            (uint160 sqrtPriceX96,,,) = stateView.getSlot0(PoolId.wrap(managed.poolId));
            int256 exposure = ExposureMath.managedEthExposureWad(
                sqrtPriceX96,
                managed.tickLower,
                managed.tickUpper,
                managed.liquidity,
                managed.token0IsEth,
                managed.token0Decimals,
                managed.token1Decimals
            );
            uint256 priceWad = ExposureMath.priceWadFromSqrtPriceX96(
                sqrtPriceX96, managed.token0IsEth, managed.token0Decimals, managed.token1Decimals
            );
            EpochParams memory params = epochParams[epochId];
            _maybeSignal(
                -(exposure * int256(params.hedgeRatioBps) / int256(BPS)), exposure, priceWad, sqrtPriceX96, params
            );
        }
        return (IHooks.afterSwap.selector, 0);
    }

    function _maybeSignal(
        int256 target,
        int256 exposure,
        uint256 priceWad,
        uint160 sqrtPriceX96,
        EpochParams memory params
    ) internal {
        latestDesiredTarget = target;
        if (requestOutstanding) return; // keep the latest target, wait for acknowledgement
        if (lastSignalTime == 0) {
            _emitSignal(nextRequestId++, target, exposure, priceWad, sqrtPriceX96, false);
            return;
        }

        uint256 base = ExposureMath.abs(lastSignaledTarget);
        if (base == 0) base = ExposureMath.abs(target);
        uint256 drift = ExposureMath.abs(target - lastSignaledTarget);
        uint256 criticalThreshold = base * params.criticalDriftBps / BPS;
        bool critical = lastSignaledTarget != 0 && drift >= criticalThreshold;

        if (!critical) {
            if (block.timestamp < lastSignalTime + params.cooldownSeconds) return;
            uint256 band = base * params.driftBandBps / BPS;
            if (drift < band) return;
        }
        _emitSignal(nextRequestId++, target, exposure, priceWad, sqrtPriceX96, critical);
    }

    function _emitSignal(
        uint64 id,
        int256 target,
        int256 exposure,
        uint256 priceWad,
        uint160 sqrtPriceX96,
        bool critical
    ) internal {
        // Unhedged inventory after this target is requested. This is a signal-time
        // estimate; the confirmed value is reported against the same inventory.
        uint256 unhedged = ExposureMath.abs(exposure + target);
        lastSignaledTarget = target;
        lastSignalTime = uint64(block.timestamp);
        requestOutstanding = true;
        emit HedgeTargetSet(
            epochId, id, target, uint256(exposure), priceWad, sqrtPriceX96, uint64(block.timestamp), critical, unhedged
        );
    }
}
