// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";

/// Lives on Reactive Network. Watches the owner's activity on the origin chain
/// and a cron tick on Reactive itself. When the owner has been silent for
/// `timeout` seconds it asks NomineeVault to pay out the nominees.
contract NomineeReactive is AbstractReactive {
    error NotOwner();
    error AlreadyConfigured();

    event Seen(uint256 at, uint256 originTx);
    event WarnRequested(uint256 releaseAt);
    event ReleaseRequested(uint256 silentFor);
    event Done();

    address internal constant CRON_SOURCE = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant TRANSFER_TOPIC = uint256(keccak256("Transfer(address,address,uint256)"));
    uint256 internal constant CHECKIN_TOPIC = uint256(keccak256("CheckIn(address)"));
    uint256 internal constant RELEASED_TOPIC = uint256(keccak256("Released(uint256)"));
    uint64 internal constant CALLBACK_GAS = 1_000_000;

    address public immutable deployer;
    address public immutable watched;
    uint256 public immutable chainId;
    uint256 public immutable cronTopic;
    uint256 public immutable timeout;
    uint256 public immutable warnWindow;

    address public vault;
    uint256 public lastSeen;
    bool public warned;
    bool public releaseSent;
    bool public done;

    constructor(address watched_, uint256 chainId_, uint256 cronTopic_, uint256 timeout_, uint256 warnWindow_) payable {
        deployer = msg.sender;
        watched = watched_;
        chainId = chainId_;
        cronTopic = cronTopic_;
        timeout = timeout_;
        warnWindow = warnWindow_;
        lastSeen = block.timestamp;
    }

    /// Second deploy step: the vault needs this contract's address first.
    function configure(address vault_) external {
        if (msg.sender != deployer) revert NotOwner();
        if (vault != address(0)) revert AlreadyConfigured();
        vault = vault_;
        lastSeen = block.timestamp;
        SYSTEM.subscribe(chainId, vault_, CHECKIN_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, vault_, RELEASED_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        // Any ERC-20 transfer the owner sends on the origin chain counts as a sign of life.
        SYSTEM.subscribe(
            chainId, address(0), TRANSFER_TOPIC, uint256(uint160(watched)), REACTIVE_IGNORE, REACTIVE_IGNORE
        );
        SYSTEM.subscribe(block.chainid, CRON_SOURCE, cronTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function coverDebt() external {
        _coverDebt();
    }

    function react(LogRecord calldata log) external onlySystem {
        if (done) return;

        if (log.topic0 == cronTopic && log.contractAddress == CRON_SOURCE) {
            _tick();
        } else if (log.chainId != chainId) {
            return;
        } else if (log.topic0 == RELEASED_TOPIC && log.contractAddress == vault) {
            done = true;
            SYSTEM.unsubscribe(block.chainid, CRON_SOURCE, cronTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
            emit Done();
        } else if (
            (log.topic0 == CHECKIN_TOPIC && log.contractAddress == vault)
                || (log.topic0 == TRANSFER_TOPIC && log.opCode == 3 && log.topic1 == uint256(uint160(watched)))
        ) {
            if (releaseSent) return;
            lastSeen = block.timestamp;
            warned = false;
            emit Seen(block.timestamp, log.txHash);
        }
    }

    function _tick() internal {
        uint256 silent = block.timestamp - lastSeen;
        if (silent >= timeout) {
            // Repeats every tick until the vault's Released event comes back,
            // so a dropped callback gets retried. release() is idempotent.
            releaseSent = true;
            _callback(abi.encodeWithSignature("release(address)", address(0)));
            emit ReleaseRequested(silent);
        } else if (!warned && silent + warnWindow >= timeout) {
            warned = true;
            uint256 releaseAt = lastSeen + timeout;
            _callback(abi.encodeWithSignature("warn(address,uint256)", address(0), releaseAt));
            emit WarnRequested(releaseAt);
        }
    }

    function _callback(bytes memory payload) internal {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: chainId, recipient: vault, gasLimit: CALLBACK_GAS, payload: payload
            })
        );
    }
}
