// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";

interface IERC20 {
    function balanceOf(address) external view returns (uint256);
    function transfer(address, uint256) external returns (bool);
}

/// Holds an estate (ETH plus a short list of ERC-20s) for one owner.
/// If the owner goes quiet for too long, NomineeReactive on Reactive Network
/// calls release() and everything is split between the nominees.
contract NomineeVault is AbstractCallback {
    struct Nominee {
        address wallet;
        uint16 bps;
    }

    error NotOwner();
    error AlreadyReleased();
    error BadShares();
    error TooManyTokens();
    error SendFailed();

    event CheckIn(address indexed owner);
    event Deposit(address indexed from, uint256 amount);
    event NomineesSet(address[] wallets, uint16[] bps);
    event TokenAdded(address indexed token);
    event Warning(uint256 releaseAt);
    event Released(uint256 ethAmount);

    uint256 public constant MAX_TOKENS = 8;

    address public immutable owner;
    bool public released;
    uint256 public warnedReleaseAt;
    Nominee[] internal _nominees;
    address[] public tokens;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier live() {
        if (released) revert AlreadyReleased();
        _;
    }

    constructor(IPayable callbackProxy, address reactive, address owner_, address[] memory wallets, uint16[] memory bps)
        payable
        AbstractCallback(callbackProxy, reactive)
    {
        owner = owner_;
        _setNominees(wallets, bps);
    }

    receive() external payable override {
        emit Deposit(msg.sender, msg.value);
    }

    function checkIn() external onlyOwner live {
        warnedReleaseAt = 0;
        emit CheckIn(msg.sender);
    }

    function setNominees(address[] calldata wallets, uint16[] calldata bps) external onlyOwner live {
        _setNominees(wallets, bps);
        emit CheckIn(msg.sender);
    }

    function addToken(address token) external onlyOwner live {
        if (tokens.length == MAX_TOKENS) revert TooManyTokens();
        tokens.push(token);
        emit TokenAdded(token);
    }

    function withdraw(uint256 amount) external onlyOwner live {
        _send(owner, amount);
        emit CheckIn(msg.sender);
    }

    function withdrawToken(address token, uint256 amount) external onlyOwner live {
        if (!IERC20(token).transfer(owner, amount)) revert SendFailed();
        emit CheckIn(msg.sender);
    }

    function coverDebt() external {
        _coverDebt();
    }

    function warn(address rvm, uint256 releaseAt) external onlyServiceProvider onlyCallbackSender(rvm) live {
        warnedReleaseAt = releaseAt;
        emit Warning(releaseAt);
    }

    function release(address rvm) external onlyServiceProvider onlyCallbackSender(rvm) {
        if (released) return;
        released = true;

        uint256 n = _nominees.length;
        for (uint256 t; t < tokens.length; t++) {
            IERC20 token = IERC20(tokens[t]);
            uint256 bal = token.balanceOf(address(this));
            for (uint256 i; i < n; i++) {
                uint256 share = i == n - 1 ? token.balanceOf(address(this)) : bal * _nominees[i].bps / 10_000;
                // A broken token must not lock the ETH and the other tokens.
                if (share > 0) address(token).call(abi.encodeCall(IERC20.transfer, (_nominees[i].wallet, share)));
            }
        }

        uint256 total = address(this).balance;
        for (uint256 i; i < n; i++) {
            uint256 share = i == n - 1 ? address(this).balance : total * _nominees[i].bps / 10_000;
            _send(_nominees[i].wallet, share);
        }
        emit Released(total);
    }

    function nominees() external view returns (Nominee[] memory) {
        return _nominees;
    }

    function tokenCount() external view returns (uint256) {
        return tokens.length;
    }

    function _setNominees(address[] memory wallets, uint16[] memory bps) internal {
        if (wallets.length == 0 || wallets.length != bps.length) revert BadShares();
        delete _nominees;
        uint256 sum;
        for (uint256 i; i < wallets.length; i++) {
            sum += bps[i];
            _nominees.push(Nominee(wallets[i], bps[i]));
        }
        if (sum != 10_000) revert BadShares();
        emit NomineesSet(wallets, bps);
    }

    function _send(address to, uint256 amount) internal {
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert SendFailed();
    }
}
