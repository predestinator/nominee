// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

contract TestToken {
    string public constant symbol = "tUSDC";
    uint8 public constant decimals = 6;
    mapping(address => uint256) public balanceOf;
    bool public broken;

    event Transfer(address indexed from, address indexed to, uint256 value);

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    function breakIt() external {
        broken = true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(!broken, "paused");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        emit Transfer(msg.sender, to, amount);
        return true;
    }
}
