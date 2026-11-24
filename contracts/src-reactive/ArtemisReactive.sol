// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";

/// @title ArtemisReactive
/// @notice Lasna reactive contract. Subscribes to ArtemisHook hedge signals and
/// adapter settlement events, validates origin/topic/epoch/freshness/duplicates,
/// and requests destination callbacks through the current Omni callback API.
contract ArtemisReactive is AbstractReactive {
    address private constant LEGACY_SYSTEM_ADDR = address(0x0000000000000000000000000000000000fffFfF);
    uint256 private constant CRON100_TOPIC_0 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint256 private constant MAX_OBSERVATION_AGE = 86_400; // cross-chain detection latency
    uint64 private constant REQUEST_TTL = 86_400; // destination delivery can take tens of minutes
    uint64 private constant CALLBACK_GAS_LIMIT = 2_500_000;

    uint256 private immutable _originChainId;
    uint256 private immutable _originChain;
    address private immutable _hook;
    address private immutable _adapter;
    uint256 private immutable _destinationChainId;
    uint256 private immutable _hedgeTargetTopic;
    // The deployed hook still emits the pre-critical-drift 7-field signature.
    uint256 private constant LEGACY_HEDGE_TOPIC =
        uint256(keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64)"));
    uint256 private immutable _confirmedTopic;
    uint256 private immutable _expiredTopic;
    address public immutable owner;

    address private _callbackRecipient;
    uint64 private _currentEpoch;
    uint64 private _nextDispatchId = 1;
    bool public cronEnabled = true;
    uint256 public lastCronBlock;

    mapping(bytes32 => bool) private _seenLog;
    mapping(uint64 => bool) private _seenSignal;
    mapping(uint64 => bool) private _seenRequest;

    event HedgeRelayed(
        uint64 indexed epochId,
        uint64 indexed signalId,
        uint64 dispatchId,
        address recipient,
        uint64 observationTime,
        uint64 requestTime
    );
    event SettlementRelayed(uint64 indexed requestId, uint64 dispatchId, bool expired);
    event ScheduledCheckRelayed(uint64 dispatchId, uint256 cronBlock);
    event Skipped(string reason);
    event CallbackRecipientSet(address recipient);
    event CurrentEpochSet(uint64 epochId);
    event CronEnabledSet(bool enabled);

    error Unauthorized();
    error NoRecipient();

    constructor(
        uint256 originChainId_,
        address hook_,
        address adapter_,
        uint256 destinationChainId_,
        uint64 initialEpoch_
    ) payable {
        owner = msg.sender;
        _originChainId = originChainId_;
        _originChain = originChainId_;
        _hook = hook_;
        _adapter = adapter_;
        _destinationChainId = destinationChainId_;
        _currentEpoch = initialEpoch_;
        _hedgeTargetTopic =
            uint256(keccak256("HedgeTargetSet(uint64,uint64,int256,uint256,uint256,uint160,uint64,bool,uint256)"));
        _confirmedTopic = uint256(keccak256("ExposureConfirmed(uint64,int256)"));
        _expiredTopic = uint256(keccak256("ExposureRequestExpired(uint64,int256)"));

        SYSTEM.subscribe(originChainId_, hook_, _hedgeTargetTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(originChainId_, hook_, LEGACY_HEDGE_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(originChainId_, adapter_, _confirmedTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(originChainId_, adapter_, _expiredTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        _subscribeCron();
    }

    // --- owner configuration ---------------------------------------------

    /// @notice Set after the destination callback is deployed (its constructor
    /// needs this contract's address, so the cycle is broken here).
    /// @notice Re-register origin subscriptions (used when a signature is added).
    function subscribeSignalTopics() external {
        require(msg.sender == owner, "owner");
        SYSTEM.subscribe(_originChain, _hook, _hedgeTargetTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(_originChain, _hook, LEGACY_HEDGE_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function setCallbackRecipient(address recipient_) external {
        if (msg.sender != owner) revert Unauthorized();
        _callbackRecipient = recipient_;
        emit CallbackRecipientSet(recipient_);
    }

    function setCurrentEpoch(uint64 epochId_) external {
        if (msg.sender != owner) revert Unauthorized();
        _currentEpoch = epochId_;
        emit CurrentEpochSet(epochId_);
    }

    function setCronEnabled(bool enabled_) external {
        if (msg.sender != owner) revert Unauthorized();
        cronEnabled = enabled_;
        if (enabled_) {
            _subscribeCron();
        } else {
            SYSTEM.unsubscribe(
                block.chainid, LEGACY_SYSTEM_ADDR, CRON100_TOPIC_0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
            );
        }
        emit CronEnabledSet(enabled_);
    }

    function coverDebt() external {
        _coverDebt();
    }

    function callbackRecipient() external view returns (address) {
        return _callbackRecipient;
    }

    function currentEpoch() external view returns (uint64) {
        return _currentEpoch;
    }

    // --- react ------------------------------------------------------------

    /// @inheritdoc IReactive
    function react(LogRecord calldata log_) external onlySystem {
        if (log_.topic0 == CRON100_TOPIC_0) {
            _onCron(log_);
            return;
        }
        if (log_.chainId != _originChainId) {
            emit Skipped("wrong chain");
            return;
        }
        if (log_.contractAddress == _hook && log_.topic0 == _hedgeTargetTopic) {
            _onSignal(log_);
            return;
        }
        if (log_.contractAddress == _hook && log_.topic0 == LEGACY_HEDGE_TOPIC) {
            _onLegacySignal(log_);
            return;
        }
        if (log_.contractAddress == _adapter && (log_.topic0 == _confirmedTopic || log_.topic0 == _expiredTopic)) {
            _onSettlement(log_);
            return;
        }
        emit Skipped("unmatched");
    }

    function _onSignal(LogRecord calldata log_) internal {
        if (_callbackRecipient == address(0)) {
            emit Skipped("no recipient");
            return;
        }
        if (log_.opCode != 3) {
            emit Skipped("bad signal shape");
            return;
        }
        uint64 epochId = uint64(log_.topic1);
        uint64 signalId = uint64(log_.topic2);
        // Fail closed on anything but the current epoch: stale and future epochs
        // must never drive the live strategy.
        if (epochId != _currentEpoch) {
            emit Skipped("wrong epoch");
            return;
        }
        bytes32 key = _logKey(log_);
        if (_seenLog[key] || _seenSignal[signalId]) {
            emit Skipped("duplicate signal");
            return;
        }
        _seenLog[key] = true;
        _seenSignal[signalId] = true;

        (
            int256 targetWad,
            uint256 signalExposureWad,
            uint256 priceWad,,
            uint64 observationTime,
            bool criticalDrift,
            uint256 unhedgedAtSignal
        ) = abi.decode(log_.data, (int256, uint256, uint256, uint160, uint64, bool, uint256));
        if (priceWad == 0 || block.timestamp > observationTime + MAX_OBSERVATION_AGE) {
            emit Skipped("stale observation");
            return;
        }
        _relaySignal(
            epochId, signalId, targetWad, signalExposureWad, priceWad, observationTime, criticalDrift, unhedgedAtSignal
        );
    }

    /// @notice Accept the deployed hook's older 7-field event. Critical drift is
    /// unknown there; unhedged exposure is derived from the same signal fields.
    function _onLegacySignal(LogRecord calldata log_) internal {
        if (_callbackRecipient == address(0)) {
            emit Skipped("no recipient");
            return;
        }
        if (log_.opCode != 3) {
            emit Skipped("bad signal shape");
            return;
        }
        uint64 epochId = uint64(log_.topic1);
        uint64 signalId = uint64(log_.topic2);
        if (epochId != _currentEpoch) {
            emit Skipped("wrong epoch");
            return;
        }
        bytes32 key = _logKey(log_);
        if (_seenLog[key] || _seenSignal[signalId]) {
            emit Skipped("duplicate signal");
            return;
        }
        _seenLog[key] = true;
        _seenSignal[signalId] = true;
        (int256 targetWad, uint256 exposureWad, uint256 priceWad,, uint64 observationTime) =
            abi.decode(log_.data, (int256, uint256, uint256, uint160, uint64));
        if (priceWad == 0 || block.timestamp > observationTime + MAX_OBSERVATION_AGE) {
            emit Skipped("stale observation");
            return;
        }
        int256 residual = int256(exposureWad) + targetWad;
        _relaySignal(
            epochId,
            signalId,
            targetWad,
            exposureWad,
            priceWad,
            observationTime,
            false,
            residual < 0 ? 0 : uint256(residual)
        );
    }

    function _relaySignal(
        uint64 epochId,
        uint64 signalId,
        int256 targetWad,
        uint256 signalExposureWad,
        uint256 priceWad,
        uint64 observationTime,
        bool criticalDrift,
        uint256 unhedgedAtSignal
    ) internal {
        uint64 dispatchId = _nextDispatchId++;
        uint64 expiry = uint64(block.timestamp) + REQUEST_TTL;
        bytes memory payload = abi.encodeWithSignature(
            "executeHedge(address,uint64,uint64,int256,uint256,uint256,uint256,uint64,uint64,uint64,bool,uint256)",
            address(0),
            epochId,
            signalId,
            targetWad,
            signalExposureWad,
            priceWad,
            uint256(0), // collateralDelta: configured by the vault/operator at activation
            expiry,
            observationTime,
            dispatchId,
            criticalDrift,
            unhedgedAtSignal
        );
        _requestCallback(payload);
        emit HedgeRelayed(epochId, signalId, dispatchId, _callbackRecipient, observationTime, uint64(block.timestamp));
    }

    function _onSettlement(LogRecord calldata log_) internal {
        if (_callbackRecipient == address(0)) {
            emit Skipped("no recipient");
            return;
        }
        if (log_.opCode != 2) {
            emit Skipped("bad settlement shape");
            return;
        }
        bytes32 key = _logKey(log_);
        if (_seenLog[key]) {
            emit Skipped("duplicate settlement");
            return;
        }
        _seenLog[key] = true;
        uint64 requestId = uint64(log_.topic1);
        if (_seenRequest[requestId]) {
            emit Skipped("duplicate request");
            return;
        }
        _seenRequest[requestId] = true;
        bool expired = log_.topic0 == _expiredTopic;

        uint64 dispatchId = _nextDispatchId++;
        bytes memory payload = abi.encodeWithSignature(
            "settleHedge(address,uint64,uint64,bool,uint64)",
            address(0),
            requestId,
            dispatchId,
            expired,
            uint64(block.timestamp)
        );
        _requestCallback(payload);
        emit SettlementRelayed(requestId, dispatchId, expired);
    }

    function _onCron(LogRecord calldata log_) internal {
        lastCronBlock = log_.blockNumber;
        if (!cronEnabled || _callbackRecipient == address(0)) return;
        uint64 dispatchId = _nextDispatchId++;
        bytes memory payload = abi.encodeWithSignature(
            "scheduledCheck(address,uint64,uint64)", address(0), dispatchId, uint64(block.timestamp)
        );
        _requestCallback(payload);
        emit ScheduledCheckRelayed(dispatchId, log_.blockNumber);
    }

    function _requestCallback(bytes memory payload_) internal {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: _destinationChainId,
                recipient: _callbackRecipient,
                gasLimit: CALLBACK_GAS_LIMIT,
                payload: payload_
            })
        );
    }

    function _subscribeCron() internal {
        SYSTEM.subscribe(
            block.chainid, LEGACY_SYSTEM_ADDR, CRON100_TOPIC_0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
    }

    function _logKey(LogRecord calldata log_) internal pure returns (bytes32) {
        return keccak256(abi.encode(log_.chainId, log_.txHash, log_.logIndex, log_.blockHash));
    }
}
