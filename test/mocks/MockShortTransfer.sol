// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {MockToken} from "./MockToken.sol";

contract MockShortTransfer is MockToken {
    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        _transfer(_msgSender(), to, amount - 1);
        return true;
    }
}
