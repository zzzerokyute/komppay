// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {StdUtils} from "forge-std/StdUtils.sol";
import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {KompPay} from "../src/KompPay.sol";
import {MockBurnToken} from "./mocks/MockBurnToken.sol";

contract KompPayHandler is StdUtils {
    address private constant PAYER = address(0xCAFE);
    address public constant TREASURY = address(0xBEEF);
    Vm private constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    KompPay public immutable pay;
    MockBurnToken public immutable token;

    uint256 public paid;
    uint256 public burned;
    bool public expiryDecreased;
    bool public priceOutOfBand;

    bytes32[] internal _seen;
    mapping(bytes32 => bool) public known;
    mapping(bytes32 => uint256) public floor;

    constructor(MockBurnToken token_) {
        token = token_;
        pay = new KompPay(address(token_), TREASURY, address(this), 500);
    }

    function setPrice(uint256 nextPrice) external {
        uint256 before = pay.price();
        uint256 floorPrice = before / 2;
        if (floorPrice == 0) floorPrice = 1;
        uint256 cap = before > type(uint256).max / 2 ? type(uint256).max : before * 2;
        nextPrice = bound(nextPrice, floorPrice, cap);
        if (pay.priceEffectiveAt() != 0) pay.cancelPrice();
        pay.proposePrice(nextPrice);
        VM.warp(block.timestamp + pay.PRICE_DELAY());
        pay.applyPrice();
        uint256 afterPrice = pay.price();
        if (afterPrice == 0 || afterPrice < before / 2 || afterPrice > before * 2) priceOutOfBand = true;
    }

    function subscribe(bytes32 accountId, uint8 months) external {
        months = uint8(bound(uint256(months), 1, 255));
        uint256 amount = pay.price() * uint256(months);
        token.mint(PAYER, amount);
        VM.prank(PAYER);
        token.approve(address(pay), amount);

        uint256 beforeExpiry = pay.expiresAt(accountId);
        uint256 supplyBefore = token.totalSupply();
        VM.prank(PAYER);
        pay.subscribe(accountId, months, type(uint256).max);
        uint256 afterExpiry = pay.expiresAt(accountId);

        if (afterExpiry < beforeExpiry) expiryDecreased = true;
        if (known[accountId] && beforeExpiry < floor[accountId]) expiryDecreased = true;
        if (!known[accountId]) {
            known[accountId] = true;
            _seen.push(accountId);
        }
        floor[accountId] = afterExpiry;
        paid += amount;
        burned += supplyBefore - token.totalSupply();
    }

    function warp(uint32 delta) external {
        VM.warp(block.timestamp + delta);
    }

    function seenCount() external view returns (uint256) {
        return _seen.length;
    }

    function seenAt(uint256 index) external view returns (bytes32) {
        return _seen[index];
    }
}

contract KompPayInvariantTest is Test {
    KompPayHandler internal handler;
    KompPay internal pay;
    MockBurnToken internal token;

    function setUp() public {
        token = new MockBurnToken();
        handler = new KompPayHandler(token);
        pay = handler.pay();

        bytes4[] memory selectors = new bytes4[](3);
        selectors[0] = handler.subscribe.selector;
        selectors[1] = handler.warp.selector;
        selectors[2] = handler.setPrice.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function invariant_contractHoldsNothing() public view {
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function invariant_expiryNeverDecreases() public view {
        assertFalse(handler.expiryDecreased());
        uint256 count = handler.seenCount();
        for (uint256 i = 0; i < count; ++i) {
            bytes32 accountId = handler.seenAt(i);
            assertGe(pay.expiresAt(accountId), handler.floor(accountId));
        }
    }

    function invariant_paidSplitsBetweenBurnAndTreasury() public view {
        assertEq(handler.burned() + token.balanceOf(handler.TREASURY()), handler.paid());
    }

    function invariant_priceStaysInBand() public view {
        assertFalse(handler.priceOutOfBand());
        assertGt(pay.price(), 0);
    }
}
