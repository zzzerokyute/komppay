// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IKompPay} from "./IKompPay.sol";

contract KompPay is IKompPay, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant PRICE = 100_000 ether;
    uint256 public constant MONTH = 30 days;

    address public immutable token;
    bool public immutable burnable;

    mapping(bytes32 accountId => uint256 expiry) public expiresAt;

    constructor(address token_) {
        if (token_.code.length == 0) revert InvalidToken();
        token = token_;
        burnable = false;
    }

    function subscribe(bytes32 accountId, uint8 months) external nonReentrant {
        if (months == 0) revert ZeroMonths();

        uint256 amount = PRICE * uint256(months);
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        uint256 start = expiresAt[accountId];
        if (block.timestamp > start) {
            start = block.timestamp;
        }
        uint256 newExpiry = start + MONTH * uint256(months);
        expiresAt[accountId] = newExpiry;

        emit Subscribed(accountId, msg.sender, months, amount, newExpiry);
    }
}
