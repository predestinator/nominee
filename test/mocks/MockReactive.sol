// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";

/// Stand-in for the Reactive system contract at 0x8888...8888.
contract MockSystem {
    struct Sub {
        uint256 chainId;
        address origin;
        uint256 topic0;
        uint256 topic1;
        bool active;
    }

    struct Pending {
        address sender;
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        bytes payload;
    }

    event CallbackRequest(
        uint256 indexed chainId, address indexed sender, address indexed recipient, uint64 gasLimit, bytes payload
    );

    Sub[] public subs;
    Pending[] internal _pending;

    receive() external payable {}

    function debt(address) external pure returns (uint256) {
        return 0;
    }

    function subscribe(uint256 c, address o, uint256 t0, uint256 t1, uint256, uint256) external {
        subs.push(Sub(c, o, t0, t1, true));
    }

    function unsubscribe(uint256 c, address o, uint256 t0, uint256 t1, uint256, uint256) external {
        for (uint256 i; i < subs.length; i++) {
            Sub storage s = subs[i];
            if (s.chainId == c && s.origin == o && s.topic0 == t0 && s.topic1 == t1) s.active = false;
        }
    }

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory cfg) external {
        _pending.push(Pending(msg.sender, cfg.chainId, cfg.recipient, cfg.gasLimit, cfg.payload));
        emit CallbackRequest(cfg.chainId, msg.sender, cfg.recipient, cfg.gasLimit, cfg.payload);
    }

    function subCount() external view returns (uint256) {
        return subs.length;
    }

    function activeCount() external view returns (uint256 n) {
        for (uint256 i; i < subs.length; i++) {
            if (subs[i].active) n++;
        }
    }

    function pendingCount() external view returns (uint256) {
        return _pending.length;
    }

    function takeAll() external returns (Pending[] memory out) {
        out = _pending;
        delete _pending;
    }
}

/// Stand-in for a destination-chain callback proxy. Overwrites the first
/// argument with the requesting reactive contract, like the real one does.
contract MockProxy {
    receive() external payable {}

    function debt(address) external pure returns (uint256) {
        return 0;
    }

    function deliver(address sender, address recipient, uint64 gasLimit, bytes memory payload)
        external
        returns (bool ok)
    {
        assembly {
            mstore(add(payload, 36), sender)
        }
        (ok,) = recipient.call{gas: gasLimit}(payload);
    }
}
