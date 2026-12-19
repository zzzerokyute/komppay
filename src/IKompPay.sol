// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

interface IKompPay {
    error ZeroMonths();
    error InvalidToken();
    error InvalidTreasury();
    error BurnBpsAboveMax(uint16 burnBps);
    error FeeOnTransfer(uint256 expected, uint256 received);
    error BurnFailed();
    error HoldsTokens(uint256 balance);
    error PriceAboveMax(uint256 price, uint256 maxPricePerMonth);
    error PriceOutOfBounds(uint256 current, uint256 proposed);
    error NoProposal();
    error PriceNotReady(uint256 effectiveAt);
    error BurnBpsNotReady(uint256 effectiveAt);
    error RenounceDisabled();

    event Subscribed(
        bytes32 indexed accountId,
        address indexed payer,
        uint8 months,
        uint256 amount,
        uint256 burned,
        uint256 toTreasury,
        uint256 newExpiry
    );
    event PriceProposed(uint256 newPrice, uint256 effectiveAt);
    event PriceChanged(uint256 oldPrice, uint256 newPrice);
    event BurnBpsProposed(uint16 newBurnBps, uint256 effectiveAt);
    event BurnBpsChanged(uint16 oldBurnBps, uint16 newBurnBps);

    function token() external view returns (address);
    function treasury() external view returns (address);
    function burnBps() external view returns (uint16);
    function proposedBurnBps() external view returns (uint16);
    function burnBpsEffectiveAt() external view returns (uint256);
    function MAX_BURN_BPS() external view returns (uint16);
    function BURN_BPS_DELAY() external view returns (uint256);
    function price() external view returns (uint256);
    function proposedPrice() external view returns (uint256);
    function priceEffectiveAt() external view returns (uint256);
    function MONTH() external view returns (uint256);
    function PRICE_DELAY() external view returns (uint256);
    function expiresAt(bytes32 accountId) external view returns (uint256);
    function subscribe(bytes32 accountId, uint8 months, uint256 maxPricePerMonth) external;
    function proposePrice(uint256 newPrice) external;
    function applyPrice() external;
    function cancelPrice() external;
    function proposeBurnBps(uint16 newBurnBps) external;
    function executeBurnBps() external;
    function cancelBurnBps() external;
}
