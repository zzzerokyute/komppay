// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {MockToken} from "./MockToken.sol";

contract MockBurnToken is MockToken {
    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }
}
