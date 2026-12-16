// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {stdError} from "forge-std/StdError.sol";
import {StdStorage, stdStorage} from "forge-std/StdStorage.sol";
import {Test} from "forge-std/Test.sol";
import {IKompPay} from "../src/IKompPay.sol";
import {KompPay} from "../src/KompPay.sol";
import {MockBurnToken} from "./mocks/MockBurnToken.sol";
import {
    MockBurnAlwaysFalse,
    MockBurnFalse,
    MockBurnKeepsBalance,
    MockBurnReverts,
    MockBurnShortReturn
} from "./mocks/MockBurnVariants.sol";
import {MockFeeToken} from "./mocks/MockFeeToken.sol";
import {MockToken} from "./mocks/MockToken.sol";

contract KompPayTest is Test {
    using stdStorage for StdStorage;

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

    function test_subscribe_sinksTokensAlreadyHeld() public {
        MockBurnToken burning = new MockBurnToken();
        KompPay burningPay = new KompPay(address(burning));
        bytes32 accountId = bytes32(uint256(14));
        uint256 gift = 1 ether;

        burning.mint(address(burningPay), gift);
        burning.mint(payer, PRICE);
        vm.prank(payer);
        burning.approve(address(burningPay), PRICE);

        uint256 supplyBefore = burning.totalSupply();
        vm.prank(payer);
        burningPay.subscribe(accountId, 1);

        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.totalSupply(), supplyBefore - PRICE - gift);
        assertEq(burningPay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_sendsHeldTokensToDead() public {
        uint256 gift = 1 ether;
        bytes32 accountId = bytes32(uint256(15));

        token.mint(address(pay), gift);
        token.mint(payer, PRICE);
        vm.prank(payer);
        token.approve(address(pay), PRICE);

        vm.prank(payer);
        pay.subscribe(accountId, 1);

        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(DEAD), PRICE + gift);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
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

    function test_constructor_rejectsAddressWithoutCode() public {
        vm.expectRevert(IKompPay.InvalidToken.selector);
        new KompPay(address(0));

        vm.expectRevert(IKompPay.InvalidToken.selector);
        new KompPay(makeAddr("eoa"));
    }

    function test_subscribe_revertsOnZeroMonths() public {
        bytes32 accountId = bytes32(uint256(1));

        vm.expectRevert(IKompPay.ZeroMonths.selector);
        vm.prank(payer);
        pay.subscribe(accountId, 0);

        assertEq(pay.expiresAt(accountId), 0);
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function test_subscribe_revertsWhenAllowanceIsShort() public {
        bytes32 accountId = bytes32(uint256(1));
        token.mint(payer, PRICE);

        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(pay), 0, PRICE)
        );
        vm.prank(payer);
        pay.subscribe(accountId, 1);

        assertEq(pay.expiresAt(accountId), 0);
        assertEq(token.balanceOf(payer), PRICE);
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function test_subscribe_revertsWhenBalanceIsShort() public {
        bytes32 accountId = bytes32(uint256(1));
        vm.prank(payer);
        token.approve(address(pay), PRICE);

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, payer, 0, PRICE));
        vm.prank(payer);
        pay.subscribe(accountId, 1);

        assertEq(pay.expiresAt(accountId), 0);
        assertEq(token.balanceOf(DEAD), 0);
    }

    function test_subscribe_scalesPriceAndDuration() public {
        uint8 months = 3;
        bytes32 accountId = bytes32(uint256(4));
        uint256 amount = PRICE * months;
        uint256 expiry = block.timestamp + MONTH * months;
        _fund(pay, token, amount);

        vm.expectEmit(true, true, false, true, address(pay));
        emit IKompPay.Subscribed(accountId, payer, months, amount, expiry);

        vm.prank(payer);
        pay.subscribe(accountId, months);

        assertEq(pay.expiresAt(accountId), expiry);
        assertEq(token.balanceOf(DEAD), amount);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.totalSupply(), amount);
    }

    function test_subscribe_renewsFromTheOldExpiryUntilItPasses() public {
        bytes32 accountId = bytes32(uint256(5));
        _fund(pay, token, PRICE * 3);

        vm.prank(payer);
        pay.subscribe(accountId, 1);
        uint256 expiry = block.timestamp + MONTH;

        vm.warp(expiry - 1);
        vm.prank(payer);
        pay.subscribe(accountId, 1);
        assertEq(pay.expiresAt(accountId), expiry + MONTH);

        vm.warp(expiry + MONTH);
        vm.prank(payer);
        pay.subscribe(accountId, 1);
        assertEq(pay.expiresAt(accountId), expiry + MONTH * 2);
    }

    function test_subscribe_restartsAfterExpiry() public {
        bytes32 accountId = bytes32(uint256(6));
        _fund(pay, token, PRICE * 2);

        vm.prank(payer);
        pay.subscribe(accountId, 1);
        uint256 expiry = pay.expiresAt(accountId);

        vm.warp(expiry + 1);
        uint256 restarted = block.timestamp + MONTH;
        vm.prank(payer);
        pay.subscribe(accountId, 1);

        assertEq(pay.expiresAt(accountId), restarted);
        assertGt(restarted, expiry + MONTH);
    }

    function test_subscribe_accepts255MonthsFromNow() public {
        bytes32 accountId = bytes32(uint256(7));
        uint256 amount = PRICE * 255;
        _fund(pay, token, amount);

        vm.prank(payer);
        pay.subscribe(accountId, 255);

        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH * 255);
        assertEq(token.balanceOf(DEAD), amount);
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function test_subscribe_acceptsTheZeroAccountId() public {
        address other = makeAddr("other");
        token.mint(other, PRICE);
        vm.prank(other);
        token.approve(address(pay), PRICE);

        vm.prank(other);
        pay.subscribe(bytes32(0), 1);

        assertEq(pay.expiresAt(bytes32(0)), block.timestamp + MONTH);
        assertEq(token.balanceOf(DEAD), PRICE);
    }

    function test_subscribe_revertsWhenExpiryWouldOverflow() public {
        bytes32 accountId = bytes32(uint256(8));
        uint256 parked = type(uint256).max - MONTH + 1;
        stdstore.target(address(pay)).sig(pay.expiresAt.selector).with_key(accountId).checked_write(parked);
        _fund(pay, token, PRICE);

        vm.expectRevert(stdError.arithmeticError);
        vm.prank(payer);
        pay.subscribe(accountId, 1);

        assertEq(pay.expiresAt(accountId), parked);
        assertEq(token.balanceOf(payer), PRICE);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(DEAD), 0);
    }

    function test_subscribe_revertsWhenBurnReturnsFalse() public {
        MockBurnFalse burning = new MockBurnFalse();
        KompPay burningPay = new KompPay(address(burning));
        bytes32 accountId = bytes32(uint256(9));
        _fund(burningPay, burning, PRICE);

        assertTrue(burningPay.burnable());
        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.totalSupply(), PRICE);
    }

    function test_subscribe_sendsToDeadWhenBurnReturnsFalse() public {
        MockBurnAlwaysFalse burning = new MockBurnAlwaysFalse();
        KompPay burningPay = new KompPay(address(burning));
        bytes32 accountId = bytes32(uint256(10));
        _fund(burningPay, burning, PRICE);

        vm.prank(payer);
        burningPay.subscribe(accountId, 1);

        assertFalse(burningPay.burnable());
        assertEq(burningPay.expiresAt(accountId), block.timestamp + MONTH);
        assertEq(burning.balanceOf(DEAD), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.totalSupply(), PRICE);
    }

    function test_subscribe_revertsWhenBurnReverts() public {
        MockBurnReverts burning = new MockBurnReverts();
        KompPay burningPay = new KompPay(address(burning));
        bytes32 accountId = bytes32(uint256(11));
        _fund(burningPay, burning, PRICE);

        assertTrue(burningPay.burnable());
        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(DEAD), 0);
    }

    function test_subscribe_revertsWhenBurnLeavesABalance() public {
        MockBurnKeepsBalance burning = new MockBurnKeepsBalance();
        KompPay burningPay = new KompPay(address(burning));
        bytes32 accountId = bytes32(uint256(12));
        _fund(burningPay, burning, PRICE);

        assertTrue(burningPay.burnable());
        vm.expectRevert(abi.encodeWithSelector(IKompPay.HoldsTokens.selector, PRICE));
        vm.prank(payer);
        burningPay.subscribe(accountId, 1);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.totalSupply(), PRICE);
    }

    function test_subscribe_sendsToDeadWhenBurnReturnsGarbage() public {
        MockBurnShortReturn burning = new MockBurnShortReturn();
        KompPay burningPay = new KompPay(address(burning));
        bytes32 accountId = bytes32(uint256(13));
        _fund(burningPay, burning, PRICE);

        vm.prank(payer);
        burningPay.subscribe(accountId, 1);

        assertFalse(burningPay.burnable());
        assertEq(burningPay.expiresAt(accountId), block.timestamp + MONTH);
        assertEq(burning.balanceOf(DEAD), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
    }

    function testFuzz_expiryAndPrice(uint8 firstMonths, uint8 secondMonths, bytes32 accountId, uint32 gap) public {
        uint256 first = bound(uint256(firstMonths), 1, 255);
        uint256 second = bound(uint256(secondMonths), 1, 255);

        _fuzzPayments(token, pay, false, first, second, accountId, gap);

        MockBurnToken burning = new MockBurnToken();
        KompPay burningPay = new KompPay(address(burning));
        _fuzzPayments(burning, burningPay, true, first, second, accountId, gap);
    }

    function _fuzzPayments(
        MockToken coin,
        KompPay target,
        bool burns,
        uint256 firstMonths,
        uint256 secondMonths,
        bytes32 accountId,
        uint32 gap
    ) internal {
        uint256 firstCost = PRICE * firstMonths;
        uint256 secondCost = PRICE * secondMonths;
        _fund(target, coin, firstCost + secondCost);

        uint256 supplyBefore = coin.totalSupply();
        uint256 deadBefore = coin.balanceOf(DEAD);

        vm.prank(payer);
        target.subscribe(accountId, uint8(firstMonths));
        uint256 firstExpiry = block.timestamp + MONTH * firstMonths;
        assertEq(target.expiresAt(accountId), firstExpiry);
        assertEq(coin.balanceOf(address(target)), 0);

        vm.warp(block.timestamp + gap);
        vm.prank(payer);
        target.subscribe(accountId, uint8(secondMonths));

        uint256 secondExpiry =
            block.timestamp > firstExpiry ? block.timestamp + MONTH * secondMonths : firstExpiry + MONTH * secondMonths;
        assertEq(target.expiresAt(accountId), secondExpiry);
        assertEq(coin.balanceOf(address(target)), 0);
        assertEq(coin.balanceOf(payer), 0);

        if (burns) {
            assertEq(supplyBefore - coin.totalSupply(), firstCost + secondCost);
            assertEq(coin.balanceOf(DEAD), deadBefore);
        } else {
            assertEq(coin.balanceOf(DEAD) - deadBefore, firstCost + secondCost);
            assertEq(coin.totalSupply(), supplyBefore);
        }
    }

    function _fund(KompPay target, MockToken coin, uint256 amount) internal {
        coin.mint(payer, amount);
        vm.prank(payer);
        coin.approve(address(target), amount);
    }
}
