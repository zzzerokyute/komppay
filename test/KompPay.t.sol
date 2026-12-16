// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IKompPay} from "../src/IKompPay.sol";
import {KompPay} from "../src/KompPay.sol";
import {MockToken} from "./mocks/MockToken.sol";

contract KompPayTest is Test {
    uint256 internal constant PRICE = 100_000 ether;
    uint256 internal constant MONTH = 30 days;

    KompPay internal pay;
    MockToken internal token;
    address internal payer;

    function setUp() public {
        token = new MockToken();
        pay = new KompPay(address(token));
        payer = makeAddr("payer");
    }

    function test_subscribe_pullsPriceAndExtendsExpiry() public {
        bytes32 accountId = bytes32(uint256(1));
        token.mint(payer, PRICE);

        vm.prank(payer);
        token.approve(address(pay), PRICE);

        uint256 supplyBefore = token.totalSupply();
        uint256 expiry = block.timestamp + MONTH;

        vm.expectEmit(true, true, false, true, address(pay));
        emit IKompPay.Subscribed(accountId, payer, 1, PRICE, expiry);

        vm.prank(payer);
        pay.subscribe(accountId, 1);

        assertEq(pay.PRICE(), PRICE);
        assertEq(pay.MONTH(), MONTH);
        assertEq(pay.expiresAt(accountId), expiry);
        assertEq(token.balanceOf(address(pay)), PRICE);
        assertEq(token.balanceOf(payer), 0);
        assertEq(token.totalSupply(), supplyBefore);
        assertFalse(pay.burnable());
    }
}
