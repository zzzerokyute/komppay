// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IKompPay} from "./IKompPay.sol";

contract KompPay is IKompPay, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant MONTH = 30 days;

    uint256 public price = 100_000 ether;

    address public immutable token;

    mapping(bytes32 accountId => uint256 expiry) public expiresAt;

    constructor(address token_) {
        if (token_.code.length == 0) revert InvalidToken();
        token = token_;
    }

    function subscribe(bytes32 accountId, uint8 months, uint256 maxPricePerMonth) external nonReentrant {
        if (months == 0) revert ZeroMonths();

        uint256 pricePerMonth = price;
        if (pricePerMonth > maxPricePerMonth) revert PriceAboveMax(pricePerMonth, maxPricePerMonth);

        uint256 amount = pricePerMonth * uint256(months);
        uint256 balanceBefore = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        uint256 received = IERC20(token).balanceOf(address(this)) - balanceBefore;
        if (received != amount) revert FeeOnTransfer(amount, received);

        _burnHeld();

        uint256 start = expiresAt[accountId];
        if (block.timestamp > start) {
            start = block.timestamp;
        }
        uint256 newExpiry = start + MONTH * uint256(months);
        expiresAt[accountId] = newExpiry;

        emit Subscribed(accountId, msg.sender, months, amount, newExpiry);
    }

    function _burnHeld() private {
        uint256 held = IERC20(token).balanceOf(address(this));
        if (!_tryBurn(held)) revert BurnFailed();
        uint256 leftover = IERC20(token).balanceOf(address(this));
        if (leftover != 0) revert HoldsTokens(leftover);
    }

    function _tryBurn(uint256 amount) private returns (bool) {
        (bool ok, bytes memory data) = token.call(abi.encodeWithSignature("burn(uint256)", amount));
        if (!ok) return false;
        if (data.length == 0) return true;
        if (data.length != 32) return false;
        return abi.decode(data, (bool));
    }
}
