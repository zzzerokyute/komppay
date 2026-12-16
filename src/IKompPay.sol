// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

interface IKompPay {
    error ZeroMonths();
    error InvalidToken();
    error FeeOnTransfer(uint256 expected, uint256 received);
    error BurnFailed();
    error HoldsTokens(uint256 balance);
    error PriceAboveMax(uint256 price, uint256 maxPricePerMonth);

    event Subscribed(bytes32 indexed accountId, address indexed payer, uint8 months, uint256 amount, uint256 newExpiry);

    function token() external view returns (address);
    function price() external view returns (uint256);
    function MONTH() external view returns (uint256);
    function expiresAt(bytes32 accountId) external view returns (uint256);
    function subscribe(bytes32 accountId, uint8 months, uint256 maxPricePerMonth) external;
}
