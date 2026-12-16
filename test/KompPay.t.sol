// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {stdError} from "forge-std/StdError.sol";
import {StdStorage, stdStorage} from "forge-std/StdStorage.sol";
import {Test} from "forge-std/Test.sol";
import {IKompPay} from "../src/IKompPay.sol";
import {KompPay} from "../src/KompPay.sol";
import {MockBurnToken} from "./mocks/MockBurnToken.sol";
import {
    MockBurnFalse,
    MockBurnKeepsBalance,
    MockBurnLongReturn,
    MockBurnReverts,
    MockBurnShortReturn
} from "./mocks/MockBurnVariants.sol";
import {MockFeeToken} from "./mocks/MockFeeToken.sol";
import {MockToken} from "./mocks/MockToken.sol";

contract KompPayTest is Test {
    using stdStorage for StdStorage;

    uint256 internal constant PRICE = 100_000 ether;
    uint256 internal constant MONTH = 30 days;

    KompPay internal pay;
    MockBurnToken internal token;
    address internal owner;
    address internal payer;

    function setUp() public {
        owner = makeAddr("owner");
        token = new MockBurnToken();
        pay = new KompPay(address(token), owner);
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
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(pay.price(), PRICE);
        assertEq(pay.MONTH(), MONTH);
        assertEq(pay.expiresAt(accountId), expiry);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(payer), 0);
        assertEq(token.totalSupply(), supplyBefore - PRICE);
    }

    function test_subscribe_revertsWhenPriceExceedsTheCap() public {
        bytes32 accountId = bytes32(uint256(2));
        _fund(pay, token, PRICE);

        vm.expectRevert(abi.encodeWithSelector(IKompPay.PriceAboveMax.selector, PRICE, PRICE - 1));
        vm.prank(payer);
        pay.subscribe(accountId, 1, PRICE - 1);

        assertEq(pay.expiresAt(accountId), 0);
        assertEq(token.balanceOf(payer), PRICE);

        vm.prank(payer);
        pay.subscribe(accountId, 1, PRICE);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_burnsThePayment() public {
        bytes32 accountId = bytes32(uint256(1));
        _fund(pay, token, PRICE);
        uint256 supplyBefore = token.totalSupply();

        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(token.totalSupply(), supplyBefore - PRICE);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_sinksTokensAlreadyHeld() public {
        bytes32 accountId = bytes32(uint256(14));
        uint256 gift = 1 ether;

        token.mint(address(pay), gift);
        _fund(pay, token, PRICE);

        uint256 supplyBefore = token.totalSupply();
        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.totalSupply(), supplyBefore - PRICE - gift);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_revertsWhenTheTokenTakesAFee() public {
        MockFeeToken feeToken = new MockFeeToken(1);
        KompPay feePay = new KompPay(address(feeToken), owner);
        bytes32 accountId = bytes32(uint256(1));

        feeToken.mint(payer, PRICE);
        vm.prank(payer);
        feeToken.approve(address(feePay), PRICE);

        vm.expectRevert(abi.encodeWithSelector(IKompPay.FeeOnTransfer.selector, PRICE, PRICE - 1));
        vm.prank(payer);
        feePay.subscribe(accountId, 1, type(uint256).max);

        assertEq(feePay.expiresAt(accountId), 0);
        assertEq(feeToken.balanceOf(address(feePay)), 0);
        assertEq(feeToken.balanceOf(payer), PRICE);
    }

    function test_constructor_rejectsAddressWithoutCode() public {
        vm.expectRevert(IKompPay.InvalidToken.selector);
        new KompPay(address(0), owner);

        vm.expectRevert(IKompPay.InvalidToken.selector);
        new KompPay(makeAddr("eoa"), owner);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new KompPay(address(token), address(0));
    }

    function test_subscribe_revertsOnZeroMonths() public {
        bytes32 accountId = bytes32(uint256(1));

        vm.expectRevert(IKompPay.ZeroMonths.selector);
        vm.prank(payer);
        pay.subscribe(accountId, 0, type(uint256).max);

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
        pay.subscribe(accountId, 1, type(uint256).max);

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
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(pay.expiresAt(accountId), 0);
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function test_subscribe_scalesPriceAndDuration() public {
        uint8 months = 3;
        bytes32 accountId = bytes32(uint256(4));
        uint256 amount = PRICE * months;
        uint256 expiry = block.timestamp + MONTH * months;
        _fund(pay, token, amount);
        uint256 supplyBefore = token.totalSupply();

        vm.expectEmit(true, true, false, true, address(pay));
        emit IKompPay.Subscribed(accountId, payer, months, amount, expiry);

        vm.prank(payer);
        pay.subscribe(accountId, months, type(uint256).max);

        assertEq(pay.expiresAt(accountId), expiry);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.totalSupply(), supplyBefore - amount);
    }

    function test_subscribe_renewsFromTheOldExpiryUntilItPasses() public {
        bytes32 accountId = bytes32(uint256(5));
        _fund(pay, token, PRICE * 3);

        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);
        uint256 expiry = block.timestamp + MONTH;

        vm.warp(expiry - 1);
        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);
        assertEq(pay.expiresAt(accountId), expiry + MONTH);

        vm.warp(expiry + MONTH);
        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);
        assertEq(pay.expiresAt(accountId), expiry + MONTH * 2);
    }

    function test_subscribe_restartsAfterExpiry() public {
        bytes32 accountId = bytes32(uint256(6));
        _fund(pay, token, PRICE * 2);

        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);
        uint256 expiry = pay.expiresAt(accountId);

        vm.warp(expiry + 1);
        uint256 restarted = block.timestamp + MONTH;
        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(pay.expiresAt(accountId), restarted);
        assertGt(restarted, expiry + MONTH);
    }

    function test_subscribe_accepts255MonthsFromNow() public {
        bytes32 accountId = bytes32(uint256(7));
        uint256 amount = PRICE * 255;
        _fund(pay, token, amount);

        vm.prank(payer);
        pay.subscribe(accountId, 255, type(uint256).max);

        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH * 255);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.totalSupply(), 0);
    }

    function test_subscribe_acceptsTheZeroAccountId() public {
        address other = makeAddr("other");
        token.mint(other, PRICE);
        vm.prank(other);
        token.approve(address(pay), PRICE);

        vm.prank(other);
        pay.subscribe(bytes32(0), 1, type(uint256).max);

        assertEq(pay.expiresAt(bytes32(0)), block.timestamp + MONTH);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.totalSupply(), 0);
    }

    function test_subscribe_revertsWhenExpiryWouldOverflow() public {
        bytes32 accountId = bytes32(uint256(8));
        uint256 parked = type(uint256).max - MONTH + 1;
        stdstore.target(address(pay)).sig(pay.expiresAt.selector).with_key(accountId).checked_write(parked);
        _fund(pay, token, PRICE);

        vm.expectRevert(stdError.arithmeticError);
        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(pay.expiresAt(accountId), parked);
        assertEq(token.balanceOf(payer), PRICE);
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function test_subscribe_revertsWhenBurnReturnsFalse() public {
        MockBurnFalse burning = new MockBurnFalse();
        KompPay burningPay = new KompPay(address(burning), owner);
        bytes32 accountId = bytes32(uint256(9));
        _fund(burningPay, burning, PRICE);

        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.totalSupply(), PRICE);
    }

    function test_subscribe_revertsWhenBurnReverts() public {
        MockBurnReverts burning = new MockBurnReverts();
        KompPay burningPay = new KompPay(address(burning), owner);
        bytes32 accountId = bytes32(uint256(11));
        _fund(burningPay, burning, PRICE);

        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
    }

    function test_subscribe_revertsWhenBurnLeavesABalance() public {
        MockBurnKeepsBalance burning = new MockBurnKeepsBalance();
        KompPay burningPay = new KompPay(address(burning), owner);
        bytes32 accountId = bytes32(uint256(12));
        _fund(burningPay, burning, PRICE);

        vm.expectRevert(abi.encodeWithSelector(IKompPay.HoldsTokens.selector, PRICE));
        vm.prank(payer);
        burningPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.totalSupply(), PRICE);
    }

    function test_subscribe_revertsWhenBurnReturnsLongData() public {
        MockBurnLongReturn burning = new MockBurnLongReturn();
        KompPay burningPay = new KompPay(address(burning), owner);
        bytes32 accountId = bytes32(uint256(16));
        _fund(burningPay, burning, PRICE);

        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
    }

    function test_subscribe_revertsWhenBurnReturnsGarbage() public {
        MockBurnShortReturn burning = new MockBurnShortReturn();
        KompPay burningPay = new KompPay(address(burning), owner);
        bytes32 accountId = bytes32(uint256(13));
        _fund(burningPay, burning, PRICE);

        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
    }

    function test_ownership_transfersInTwoSteps() public {
        address next = makeAddr("next");

        vm.prank(owner);
        pay.transferOwnership(next);
        assertEq(pay.owner(), owner);
        assertEq(pay.pendingOwner(), next);

        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, payer));
        pay.acceptOwnership();

        vm.prank(next);
        pay.acceptOwnership();
        assertEq(pay.owner(), next);
        assertEq(pay.pendingOwner(), address(0));
    }

    function test_renounce_isDisabled() public {
        vm.prank(owner);
        vm.expectRevert(IKompPay.RenounceDisabled.selector);
        pay.renounceOwnership();
        assertEq(pay.owner(), owner);
    }

    function test_priceChange_isOwnerOnly() public {
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, payer));
        pay.proposePrice(PRICE / 2);

        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, payer));
        pay.applyPrice();

        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, payer));
        pay.cancelPrice();
    }

    function test_proposePrice_allowsTheTopWhenTheDoubleWouldOverflow() public {
        uint256 current = type(uint256).max / 2 + 1;
        stdstore.target(address(pay)).sig(pay.price.selector).checked_write(current);

        vm.prank(owner);
        pay.proposePrice(type(uint256).max);

        assertEq(pay.price(), current);
        assertEq(pay.proposedPrice(), type(uint256).max);
    }

    function test_proposePrice_revertsOutsideTheBand() public {
        vm.startPrank(owner);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.PriceOutOfBounds.selector, PRICE, 0));
        pay.proposePrice(0);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.PriceOutOfBounds.selector, PRICE, PRICE / 2 - 1));
        pay.proposePrice(PRICE / 2 - 1);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.PriceOutOfBounds.selector, PRICE, PRICE * 2 + 1));
        pay.proposePrice(PRICE * 2 + 1);
        vm.stopPrank();
        assertEq(pay.priceEffectiveAt(), 0);
    }

    function test_applyPrice_waitsFortyEightHours() public {
        uint256 next = PRICE / 2;
        uint256 effectiveAt = block.timestamp + pay.PRICE_DELAY();

        vm.expectEmit(false, false, false, true, address(pay));
        emit IKompPay.PriceProposed(next, effectiveAt);
        vm.prank(owner);
        pay.proposePrice(next);
        assertEq(pay.proposedPrice(), next);
        assertEq(pay.price(), PRICE);

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.PriceNotReady.selector, effectiveAt));
        pay.applyPrice();

        vm.warp(effectiveAt);
        vm.expectEmit(false, false, false, true, address(pay));
        emit IKompPay.PriceChanged(PRICE, next);
        vm.prank(owner);
        pay.applyPrice();

        assertEq(pay.price(), next);
        assertEq(pay.proposedPrice(), 0);
        assertEq(pay.priceEffectiveAt(), 0);
    }

    function test_cancelPrice_dropsTheProposal() public {
        vm.prank(owner);
        pay.proposePrice(PRICE * 2);

        vm.prank(owner);
        pay.cancelPrice();
        assertEq(pay.proposedPrice(), 0);
        assertEq(pay.priceEffectiveAt(), 0);
        assertEq(pay.price(), PRICE);

        vm.warp(block.timestamp + pay.PRICE_DELAY());
        vm.prank(owner);
        vm.expectRevert(IKompPay.NoProposal.selector);
        pay.applyPrice();
    }

    function test_proposePrice_restartsTheDelay() public {
        vm.prank(owner);
        pay.proposePrice(PRICE / 2);
        uint256 first = pay.priceEffectiveAt();

        vm.warp(block.timestamp + 1 hours);
        uint256 restarted = block.timestamp + pay.PRICE_DELAY();
        vm.prank(owner);
        pay.proposePrice(PRICE * 2);

        assertEq(pay.proposedPrice(), PRICE * 2);
        assertEq(pay.priceEffectiveAt(), restarted);
        assertGt(pay.priceEffectiveAt(), first);
        assertEq(pay.price(), PRICE);
    }

    function test_priceChange_doesNotRepricePaidMonths() public {
        bytes32 accountId = bytes32(uint256(20));
        _fund(pay, token, PRICE + PRICE * 2);

        vm.prank(payer);
        pay.subscribe(accountId, 1, PRICE);
        uint256 expiry = pay.expiresAt(accountId);
        uint256 supplyAfterFirst = token.totalSupply();

        vm.prank(owner);
        pay.proposePrice(PRICE * 2);
        vm.warp(block.timestamp + pay.PRICE_DELAY());
        vm.prank(owner);
        pay.applyPrice();

        assertEq(pay.expiresAt(accountId), expiry);
        assertEq(pay.price(), PRICE * 2);

        vm.prank(payer);
        pay.subscribe(accountId, 1, PRICE * 2);
        assertEq(pay.expiresAt(accountId), expiry + MONTH);
        assertEq(token.totalSupply(), supplyAfterFirst - PRICE * 2);
    }

    function test_applyPrice_revertsWithoutAProposal() public {
        vm.prank(owner);
        vm.expectRevert(IKompPay.NoProposal.selector);
        pay.applyPrice();

        vm.prank(owner);
        vm.expectRevert(IKompPay.NoProposal.selector);
        pay.cancelPrice();
    }

    function testFuzz_priceChange(uint256 nextPrice, uint8 months, bytes32 accountId) public {
        uint256 count = bound(uint256(months), 1, 255);
        nextPrice = bound(nextPrice, PRICE / 2, PRICE * 2);
        _fund(pay, token, PRICE * count + nextPrice * count);

        vm.prank(payer);
        pay.subscribe(accountId, uint8(count), type(uint256).max);
        uint256 expiry = pay.expiresAt(accountId);

        vm.prank(owner);
        pay.proposePrice(nextPrice);
        vm.warp(block.timestamp + pay.PRICE_DELAY());
        vm.prank(owner);
        pay.applyPrice();

        assertEq(pay.price(), nextPrice);
        assertEq(pay.expiresAt(accountId), expiry);

        uint256 supplyBefore = token.totalSupply();
        vm.prank(payer);
        pay.subscribe(accountId, uint8(count), nextPrice);
        assertEq(pay.expiresAt(accountId), expiry + MONTH * count);
        assertEq(supplyBefore - token.totalSupply(), nextPrice * count);
    }

    function testFuzz_rejectsPriceOutsideTheBand(uint256 raw, bool above) public {
        uint256 nextPrice = above ? bound(raw, PRICE * 2 + 1, type(uint256).max) : bound(raw, 0, PRICE / 2 - 1);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.PriceOutOfBounds.selector, PRICE, nextPrice));
        pay.proposePrice(nextPrice);
        assertEq(pay.price(), PRICE);
        assertEq(pay.priceEffectiveAt(), 0);
    }

    function testFuzz_expiryAndPrice(uint8 firstMonths, uint8 secondMonths, bytes32 accountId, uint32 gap) public {
        uint256 first = bound(uint256(firstMonths), 1, 255);
        uint256 second = bound(uint256(secondMonths), 1, 255);
        _fuzzPayments(token, pay, first, second, accountId, gap);
    }

    function _fuzzPayments(
        MockToken coin,
        KompPay target,
        uint256 firstMonths,
        uint256 secondMonths,
        bytes32 accountId,
        uint32 gap
    ) internal {
        uint256 firstCost = PRICE * firstMonths;
        uint256 secondCost = PRICE * secondMonths;
        _fund(target, coin, firstCost + secondCost);

        uint256 supplyBefore = coin.totalSupply();

        vm.prank(payer);
        target.subscribe(accountId, uint8(firstMonths), type(uint256).max);
        uint256 firstExpiry = block.timestamp + MONTH * firstMonths;
        assertEq(target.expiresAt(accountId), firstExpiry);
        assertEq(coin.balanceOf(address(target)), 0);

        vm.warp(block.timestamp + gap);
        vm.prank(payer);
        target.subscribe(accountId, uint8(secondMonths), type(uint256).max);

        uint256 secondExpiry =
            block.timestamp > firstExpiry ? block.timestamp + MONTH * secondMonths : firstExpiry + MONTH * secondMonths;
        assertEq(target.expiresAt(accountId), secondExpiry);
        assertEq(coin.balanceOf(address(target)), 0);
        assertEq(coin.balanceOf(payer), 0);
        assertEq(supplyBefore - coin.totalSupply(), firstCost + secondCost);
    }

    function _fund(KompPay target, MockToken coin, uint256 amount) internal {
        coin.mint(payer, amount);
        vm.prank(payer);
        coin.approve(address(target), amount);
    }
}
