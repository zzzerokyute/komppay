// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IKompPay} from "../src/IKompPay.sol";
import {KompPay} from "../src/KompPay.sol";
import {MockBurnToken} from "./mocks/MockBurnToken.sol";
import {MockFeeToken} from "./mocks/MockFeeToken.sol";
import {MockToken} from "./mocks/MockToken.sol";

contract KompPayTest is Test {
    uint256 internal constant PRICE = 100_000 ether;
    uint256 internal constant MONTH = 30 days;
    address internal constant DEAD = 0x000000000000000000000000000000000000dEaD;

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
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(payer), 0);
        assertEq(token.balanceOf(DEAD), PRICE);
        assertEq(token.totalSupply(), supplyBefore);
        assertFalse(pay.burnable());
    }

    function test_subscribe_burnsThePayment() public {
        MockBurnToken burning = new MockBurnToken();
        KompPay burningPay = new KompPay(address(burning));
        bytes32 accountId = bytes32(uint256(1));

        burning.mint(payer, PRICE);
        vm.prank(payer);
        burning.approve(address(burningPay), PRICE);

        uint256 supplyBefore = burning.totalSupply();
        uint256 deadBefore = burning.balanceOf(DEAD);

        vm.prank(payer);
        burningPay.subscribe(accountId, 1);

        assertTrue(burningPay.burnable());
        assertEq(burning.totalSupply(), supplyBefore - PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.balanceOf(DEAD), deadBefore);
        assertEq(burningPay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_revertsWhenTheTokenTakesAFee() public {
        MockFeeToken feeToken = new MockFeeToken(1);
        KompPay feePay = new KompPay(address(feeToken));
        bytes32 accountId = bytes32(uint256(1));

        feeToken.mint(payer, PRICE);
        vm.prank(payer);
        feeToken.approve(address(feePay), PRICE);

        vm.expectRevert(abi.encodeWithSelector(IKompPay.FeeOnTransfer.selector, PRICE, PRICE - 1));
        vm.prank(payer);
        feePay.subscribe(accountId, 1);

        assertEq(feePay.expiresAt(accountId), 0);
        assertEq(feeToken.balanceOf(address(feePay)), 0);
        assertEq(feeToken.balanceOf(payer), PRICE);
    }
}
