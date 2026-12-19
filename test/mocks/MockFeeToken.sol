// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {MockToken} from "./MockToken.sol";

contract MockFeeToken is MockToken {
    uint256 private immutable fee;

    constructor(uint256 fee_) {
        fee = fee_;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        _spendAllowance(from, _msgSender(), amount);
        _burn(from, fee);
        _transfer(from, to, amount - fee);
        return true;
    }
}
