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
import {MockShortTransfer} from "./mocks/MockShortTransfer.sol";
import {MockFeeToken} from "./mocks/MockFeeToken.sol";
import {MockToken} from "./mocks/MockToken.sol";

contract KompPayTest is Test {
    using stdStorage for StdStorage;

    uint256 internal constant PRICE = 100_000 ether;
    uint256 internal constant MONTH = 30 days;
    uint16 internal constant BURN_BPS = 500;
    uint256 internal constant BURNED = 5_000 ether;
    uint256 internal constant TO_TREASURY = 95_000 ether;

    KompPay internal pay;
    MockBurnToken internal token;
    address internal owner;
    address internal treasury;
    address internal payer;

    function setUp() public {
        owner = makeAddr("owner");
        treasury = makeAddr("treasury");
        token = new MockBurnToken();
        pay = _deploy(token);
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
        emit IKompPay.Subscribed(accountId, payer, 1, PRICE, BURNED, TO_TREASURY, expiry);

        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(pay.price(), PRICE);
        assertEq(pay.MONTH(), MONTH);
        assertEq(pay.expiresAt(accountId), expiry);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(payer), 0);
        assertEq(token.balanceOf(treasury), TO_TREASURY);
        assertEq(token.totalSupply(), supplyBefore - BURNED);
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

    function test_subscribe_burnsTheShareAndSendsTheRestToTheTreasury() public {
        bytes32 accountId = bytes32(uint256(1));
        _fund(pay, token, PRICE);
        uint256 supplyBefore = token.totalSupply();

        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(token.totalSupply(), supplyBefore - BURNED);
        assertEq(token.balanceOf(treasury), TO_TREASURY);
        assertEq(BURNED + TO_TREASURY, PRICE);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_sendsTokensAlreadyHeldToTheTreasury() public {
        bytes32 accountId = bytes32(uint256(14));
        uint256 gift = 1 ether;

        token.mint(address(pay), gift);
        _fund(pay, token, PRICE);

        uint256 supplyBefore = token.totalSupply();
        vm.expectEmit(true, true, false, true, address(pay));
        emit IKompPay.Subscribed(accountId, payer, 1, PRICE, BURNED, TO_TREASURY + gift, block.timestamp + MONTH);

        vm.prank(payer);
        pay.subscribe(accountId, 1, type(uint256).max);

        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.totalSupply(), supplyBefore - BURNED);
        assertEq(token.balanceOf(treasury), TO_TREASURY + gift);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_atZeroBpsSendsEverythingToTheTreasuryAndCallsNoBurn() public {
        KompPay zeroPay = new KompPay(address(token), treasury, owner, 0);
        bytes32 accountId = bytes32(uint256(18));
        _fund(zeroPay, token, PRICE);
        uint256 supplyBefore = token.totalSupply();

        vm.expectCall(address(token), abi.encodeWithSelector(MockBurnToken.burn.selector), 0);
        vm.expectEmit(true, true, false, true, address(zeroPay));
        emit IKompPay.Subscribed(accountId, payer, 1, PRICE, 0, PRICE, block.timestamp + MONTH);

        vm.prank(payer);
        zeroPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(zeroPay.burnBps(), 0);
        assertEq(token.balanceOf(treasury), PRICE);
        assertEq(token.balanceOf(address(zeroPay)), 0);
        assertEq(token.totalSupply(), supplyBefore);
    }

    function test_subscribe_checksTheBurnOnlyOnceTheShareIsAboveZero() public {
        MockBurnKeepsBalance lying = new MockBurnKeepsBalance();
        KompPay lyingPay = new KompPay(address(lying), treasury, owner, 0);
        bytes32 accountId = bytes32(uint256(19));
        _fund(lyingPay, lying, PRICE * 2);

        vm.prank(payer);
        lyingPay.subscribe(accountId, 1, PRICE);
        assertEq(lying.balanceOf(treasury), PRICE);

        _changeBurnBps(lyingPay, BURN_BPS);

        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        lyingPay.subscribe(accountId, 1, PRICE);

        assertEq(lying.balanceOf(payer), PRICE);
        assertEq(lying.balanceOf(treasury), PRICE);
        assertEq(lying.totalSupply(), PRICE * 2);
    }

    function test_subscribe_makesNoBurnCallAtZeroBps() public {
        MockToken plain = new MockToken();
        KompPay plainPay = new KompPay(address(plain), treasury, owner, 0);
        bytes32 accountId = bytes32(uint256(15));
        _fund(plainPay, plain, PRICE);

        vm.expectEmit(true, true, false, true, address(plainPay));
        emit IKompPay.Subscribed(accountId, payer, 1, PRICE, 0, PRICE, block.timestamp + MONTH);

        vm.prank(payer);
        plainPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(plain.balanceOf(treasury), PRICE);
        assertEq(plain.balanceOf(address(plainPay)), 0);
        assertEq(plain.totalSupply(), PRICE);
        assertEq(plainPay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_subscribe_revertsWhenTheTreasuryTransferFallsShort() public {
        MockShortTransfer shortToken = new MockShortTransfer();
        KompPay shortPay = _deploy(shortToken);
        bytes32 accountId = bytes32(uint256(17));
        _fund(shortPay, shortToken, PRICE);

        vm.expectRevert(abi.encodeWithSelector(IKompPay.HoldsTokens.selector, 1));
        vm.prank(payer);
        shortPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(shortPay.expiresAt(accountId), 0);
        assertEq(shortToken.balanceOf(payer), PRICE);
        assertEq(shortToken.balanceOf(treasury), 0);
    }

    function test_subscribe_revertsWhenTheTokenTakesAFee() public {
        MockFeeToken feeToken = new MockFeeToken(1);
        KompPay feePay = _deploy(feeToken);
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
        new KompPay(address(0), treasury, owner, BURN_BPS);

        vm.expectRevert(IKompPay.InvalidToken.selector);
        new KompPay(makeAddr("eoa"), treasury, owner, BURN_BPS);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new KompPay(address(token), treasury, address(0), BURN_BPS);
    }

    function test_constructor_rejectsZeroTreasury() public {
        vm.expectRevert(IKompPay.InvalidTreasury.selector);
        new KompPay(address(token), address(0), owner, BURN_BPS);
    }

    function test_constructor_capsTheBurnShare() public {
        vm.expectRevert(abi.encodeWithSelector(IKompPay.BurnBpsAboveMax.selector, 1001));
        new KompPay(address(token), treasury, owner, 1001);

        KompPay top = new KompPay(address(token), treasury, owner, 1000);
        assertEq(top.burnBps(), 1000);
        assertEq(top.MAX_BURN_BPS(), 1000);
        assertEq(top.treasury(), treasury);
        assertEq(top.token(), address(token));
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
        emit IKompPay.Subscribed(accountId, payer, months, amount, BURNED * months, TO_TREASURY * months, expiry);

        vm.prank(payer);
        pay.subscribe(accountId, months, type(uint256).max);

        assertEq(pay.expiresAt(accountId), expiry);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(treasury), TO_TREASURY * months);
        assertEq(token.totalSupply(), supplyBefore - BURNED * months);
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
        assertEq(token.balanceOf(treasury), TO_TREASURY * 255);
        assertEq(token.totalSupply(), TO_TREASURY * 255);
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
        assertEq(token.balanceOf(treasury), TO_TREASURY);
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
        KompPay burningPay = _deploy(burning);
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
        KompPay burningPay = _deploy(burning);
        bytes32 accountId = bytes32(uint256(11));
        _fund(burningPay, burning, PRICE);

        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
    }

    function test_subscribe_revertsWhenBurnKeepsTheTokens() public {
        MockBurnKeepsBalance burning = new MockBurnKeepsBalance();
        KompPay burningPay = _deploy(burning);
        bytes32 accountId = bytes32(uint256(12));
        _fund(burningPay, burning, PRICE);

        vm.expectRevert(IKompPay.BurnFailed.selector);
        vm.prank(payer);
        burningPay.subscribe(accountId, 1, type(uint256).max);

        assertEq(burningPay.expiresAt(accountId), 0);
        assertEq(burning.balanceOf(payer), PRICE);
        assertEq(burning.balanceOf(address(burningPay)), 0);
        assertEq(burning.totalSupply(), PRICE);
    }

    function test_subscribe_revertsWhenBurnReturnsLongData() public {
        MockBurnLongReturn burning = new MockBurnLongReturn();
        KompPay burningPay = _deploy(burning);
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
        KompPay burningPay = _deploy(burning);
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
        assertEq(token.totalSupply(), supplyAfterFirst - BURNED * 2);
        assertEq(token.balanceOf(treasury), TO_TREASURY * 3);
    }

    function test_burnBpsChange_isOwnerOnly() public {
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, payer));
        pay.proposeBurnBps(0);

        vm.prank(owner);
        pay.proposeBurnBps(1000);
        vm.warp(block.timestamp + pay.BURN_BPS_DELAY());

        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, payer));
        pay.executeBurnBps();

        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, payer));
        pay.cancelBurnBps();

        assertEq(pay.burnBps(), BURN_BPS);
        assertEq(pay.proposedBurnBps(), 1000);
    }

    function test_proposeBurnBps_revertsAboveTheCap() public {
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.BurnBpsAboveMax.selector, 1001));
        pay.proposeBurnBps(1001);
        assertEq(pay.burnBpsEffectiveAt(), 0);

        vm.prank(owner);
        pay.proposeBurnBps(1000);
        assertEq(pay.proposedBurnBps(), 1000);
        assertEq(pay.burnBps(), BURN_BPS);
    }

    function test_executeBurnBps_waitsFortyEightHours() public {
        KompPay zeroPay = new KompPay(address(token), treasury, owner, 0);
        bytes32 accountId = bytes32(uint256(21));
        _fund(zeroPay, token, PRICE * 2);
        uint256 effectiveAt = vm.getBlockTimestamp() + 48 hours;
        assertEq(zeroPay.BURN_BPS_DELAY(), 48 hours);

        vm.expectEmit(false, false, false, true, address(zeroPay));
        emit IKompPay.BurnBpsProposed(BURN_BPS, effectiveAt);
        vm.prank(owner);
        zeroPay.proposeBurnBps(BURN_BPS);
        assertEq(zeroPay.proposedBurnBps(), BURN_BPS);
        assertEq(zeroPay.burnBpsEffectiveAt(), effectiveAt);

        vm.warp(effectiveAt - 1);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.BurnBpsNotReady.selector, effectiveAt));
        zeroPay.executeBurnBps();

        uint256 supplyBefore = token.totalSupply();
        vm.prank(payer);
        zeroPay.subscribe(accountId, 1, PRICE);
        assertEq(token.totalSupply(), supplyBefore);
        assertEq(token.balanceOf(treasury), PRICE);

        vm.warp(effectiveAt);
        vm.expectEmit(false, false, false, true, address(zeroPay));
        emit IKompPay.BurnBpsChanged(0, BURN_BPS);
        vm.prank(owner);
        zeroPay.executeBurnBps();

        assertEq(zeroPay.burnBps(), BURN_BPS);
        assertEq(zeroPay.proposedBurnBps(), 0);
        assertEq(zeroPay.burnBpsEffectiveAt(), 0);

        vm.prank(payer);
        zeroPay.subscribe(accountId, 1, PRICE);
        assertEq(token.totalSupply(), supplyBefore - BURNED);
        assertEq(token.balanceOf(treasury), PRICE + TO_TREASURY);
    }

    function test_cancelBurnBps_dropsTheProposal() public {
        vm.prank(owner);
        pay.proposeBurnBps(1000);

        vm.prank(owner);
        pay.cancelBurnBps();
        assertEq(pay.proposedBurnBps(), 0);
        assertEq(pay.burnBpsEffectiveAt(), 0);

        vm.warp(block.timestamp + pay.BURN_BPS_DELAY());
        vm.prank(owner);
        vm.expectRevert(IKompPay.NoProposal.selector);
        pay.executeBurnBps();
        assertEq(pay.burnBps(), BURN_BPS);
    }

    function test_proposeBurnBps_restartsTheDelay() public {
        vm.prank(owner);
        pay.proposeBurnBps(1000);
        uint256 first = pay.burnBpsEffectiveAt();

        vm.warp(vm.getBlockTimestamp() + 1 hours);
        uint256 restarted = vm.getBlockTimestamp() + pay.BURN_BPS_DELAY();
        vm.prank(owner);
        pay.proposeBurnBps(0);
        assertEq(pay.proposedBurnBps(), 0);
        assertEq(pay.burnBpsEffectiveAt(), restarted);

        vm.warp(first);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.BurnBpsNotReady.selector, restarted));
        pay.executeBurnBps();

        vm.warp(restarted);
        vm.prank(owner);
        pay.executeBurnBps();
        assertEq(pay.burnBps(), 0);
    }

    function test_executeBurnBps_revertsWithoutAProposal() public {
        vm.prank(owner);
        vm.expectRevert(IKompPay.NoProposal.selector);
        pay.executeBurnBps();

        vm.prank(owner);
        vm.expectRevert(IKompPay.NoProposal.selector);
        pay.cancelBurnBps();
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
        uint256 treasuryBefore = token.balanceOf(treasury);
        vm.prank(payer);
        pay.subscribe(accountId, uint8(count), nextPrice);
        assertEq(pay.expiresAt(accountId), expiry + MONTH * count);
        uint256 burned = supplyBefore - token.totalSupply();
        assertEq(burned + token.balanceOf(treasury) - treasuryBefore, nextPrice * count);
        assertEq(burned, nextPrice * count * BURN_BPS / 10_000);
    }

    function testFuzz_rejectsPriceOutsideTheBand(uint256 raw, bool above) public {
        uint256 nextPrice = above ? bound(raw, PRICE * 2 + 1, type(uint256).max) : bound(raw, 0, PRICE / 2 - 1);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IKompPay.PriceOutOfBounds.selector, PRICE, nextPrice));
        pay.proposePrice(nextPrice);
        assertEq(pay.price(), PRICE);
        assertEq(pay.priceEffectiveAt(), 0);
    }

    function testFuzz_splitsThePayment(uint16 bps, uint256 nextPrice, uint8 months, uint256 gift) public {
        bps = uint16(bound(bps, 0, pay.MAX_BURN_BPS()));
        nextPrice = bound(nextPrice, PRICE / 2, PRICE * 2);
        uint256 count = bound(uint256(months), 1, 255);
        gift = bound(gift, 0, 1e30);

        _changeBurnBps(pay, bps);
        vm.startPrank(owner);
        pay.proposePrice(nextPrice);
        vm.warp(block.timestamp + pay.PRICE_DELAY());
        pay.applyPrice();
        vm.stopPrank();

        uint256 amount = nextPrice * count;
        token.mint(address(pay), gift);
        _fund(pay, token, amount);
        uint256 supplyBefore = token.totalSupply();

        vm.prank(payer);
        pay.subscribe(bytes32(0), uint8(count), nextPrice);

        uint256 burned = supplyBefore - token.totalSupply();
        assertEq(burned, amount * bps / 10_000);
        assertLe(burned * 10, amount);
        assertEq(burned + token.balanceOf(treasury), amount + gift);
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function testFuzz_proposeBurnBps(uint16 bps) public {
        vm.prank(owner);
        if (bps > 1000) {
            vm.expectRevert(abi.encodeWithSelector(IKompPay.BurnBpsAboveMax.selector, bps));
            pay.proposeBurnBps(bps);
            assertEq(pay.burnBpsEffectiveAt(), 0);
        } else {
            pay.proposeBurnBps(bps);
            vm.warp(block.timestamp + pay.BURN_BPS_DELAY());
            vm.prank(owner);
            pay.executeBurnBps();
        }
        assertEq(pay.burnBps(), bps > 1000 ? BURN_BPS : bps);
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
        uint256 burned = supplyBefore - coin.totalSupply();
        assertEq(burned, (BURNED * firstMonths) + (BURNED * secondMonths));
        assertEq(burned + coin.balanceOf(treasury), firstCost + secondCost);
    }

    function _deploy(MockToken coin) internal returns (KompPay) {
        return new KompPay(address(coin), treasury, owner, BURN_BPS);
    }

    function _changeBurnBps(KompPay target, uint16 bps) internal {
        vm.prank(owner);
        target.proposeBurnBps(bps);
        vm.warp(vm.getBlockTimestamp() + target.BURN_BPS_DELAY());
        vm.prank(owner);
        target.executeBurnBps();
    }

    function _fund(KompPay target, MockToken coin, uint256 amount) internal {
        coin.mint(payer, amount);
        vm.prank(payer);
        coin.approve(address(target), amount);
    }
}
