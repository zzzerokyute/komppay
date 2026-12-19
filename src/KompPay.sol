// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IKompPay} from "./IKompPay.sol";

contract KompPay is IKompPay, ReentrancyGuard, Ownable2Step {
    using SafeERC20 for IERC20;

    uint256 public constant MONTH = 30 days;
    uint256 public constant PRICE_DELAY = 48 hours;
    uint256 public constant INITIAL_PRICE = 100_000 ether;
    uint16 public constant MAX_BURN_BPS = 1000;
    uint256 public constant BURN_BPS_DELAY = PRICE_DELAY;

    uint256 public price;
    uint256 public proposedPrice;
    uint256 public priceEffectiveAt;
    uint16 public burnBps;
    uint16 public proposedBurnBps;
    uint256 public burnBpsEffectiveAt;

    address public immutable token;
    address public immutable treasury;

    mapping(bytes32 accountId => uint256 expiry) public expiresAt;

    constructor(address token_, address treasury_, address initialOwner, uint16 burnBps_) Ownable(initialOwner) {
        if (token_.code.length == 0) revert InvalidToken();
        if (treasury_ == address(0)) revert InvalidTreasury();
        if (burnBps_ > MAX_BURN_BPS) revert BurnBpsAboveMax(burnBps_);
        token = token_;
        treasury = treasury_;
        burnBps = burnBps_;
        price = INITIAL_PRICE;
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

        (uint256 burned, uint256 toTreasury) = _settle(balanceBefore + received, amount);

        uint256 start = expiresAt[accountId];
        if (block.timestamp > start) {
            start = block.timestamp;
        }
        uint256 newExpiry = start + MONTH * uint256(months);
        expiresAt[accountId] = newExpiry;

        emit Subscribed(accountId, msg.sender, months, amount, burned, toTreasury, newExpiry);
    }

    function proposePrice(uint256 newPrice) external onlyOwner {
        uint256 current = price;
        uint256 floorPrice = current / 2;
        uint256 cap = current > type(uint256).max / 2 ? type(uint256).max : current * 2;
        if (newPrice == 0 || newPrice < floorPrice || newPrice > cap) revert PriceOutOfBounds(current, newPrice);

        proposedPrice = newPrice;
        uint256 effectiveAt = block.timestamp + PRICE_DELAY;
        priceEffectiveAt = effectiveAt;
        emit PriceProposed(newPrice, effectiveAt);
    }

    function applyPrice() external onlyOwner {
        uint256 effectiveAt = priceEffectiveAt;
        if (effectiveAt == 0) revert NoProposal();
        if (block.timestamp < effectiveAt) revert PriceNotReady(effectiveAt);

        uint256 oldPrice = price;
        uint256 newPrice = proposedPrice;
        price = newPrice;
        proposedPrice = 0;
        priceEffectiveAt = 0;
        emit PriceChanged(oldPrice, newPrice);
    }

    function cancelPrice() external onlyOwner {
        if (priceEffectiveAt == 0) revert NoProposal();
        proposedPrice = 0;
        priceEffectiveAt = 0;
    }

    function proposeBurnBps(uint16 newBurnBps) external onlyOwner {
        if (newBurnBps > MAX_BURN_BPS) revert BurnBpsAboveMax(newBurnBps);

        proposedBurnBps = newBurnBps;
        uint256 effectiveAt = block.timestamp + BURN_BPS_DELAY;
        burnBpsEffectiveAt = effectiveAt;
        emit BurnBpsProposed(newBurnBps, effectiveAt);
    }

    function executeBurnBps() external onlyOwner {
        uint256 effectiveAt = burnBpsEffectiveAt;
        if (effectiveAt == 0) revert NoProposal();
        if (block.timestamp < effectiveAt) revert BurnBpsNotReady(effectiveAt);

        uint16 oldBurnBps = burnBps;
        uint16 newBurnBps = proposedBurnBps;
        burnBps = newBurnBps;
        proposedBurnBps = 0;
        burnBpsEffectiveAt = 0;
        emit BurnBpsChanged(oldBurnBps, newBurnBps);
    }

    function cancelBurnBps() external onlyOwner {
        if (burnBpsEffectiveAt == 0) revert NoProposal();
        proposedBurnBps = 0;
        burnBpsEffectiveAt = 0;
    }

    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    function _settle(uint256 held, uint256 amount) private returns (uint256 burned, uint256 toTreasury) {
        burned = amount * burnBps / 10_000;
        if (burned != 0 && !_tryBurn(burned)) revert BurnFailed();
        toTreasury = IERC20(token).balanceOf(address(this));
        if (toTreasury != held - burned) revert BurnFailed();
        IERC20(token).safeTransfer(treasury, toTreasury);
        uint256 leftover = IERC20(token).balanceOf(address(this));
        if (leftover != 0) revert HoldsTokens(leftover);
    }

    function _tryBurn(uint256 amount) private returns (bool) {
        (bool ok, bytes memory data) = token.call(abi.encodeWithSignature("burn(uint256)", amount));
        if (!ok) return false;
        if (data.length > 0) {
            if (data.length < 32 || data.length > 32) return false;
            return abi.decode(data, (bool));
        }
        return true;
    }
}
