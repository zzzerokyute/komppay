// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Test} from "forge-std/Test.sol";
import {KompPay} from "../src/KompPay.sol";

contract KompPayForkTest is Test {
    address private constant KOMP = 0x11582724a2FF273B156a88e349B453c6C4288aB4;
    address private constant DEAD = 0x000000000000000000000000000000000000dEaD;
    uint256 private constant PRICE = 100_000 ether;
    uint256 private constant MONTH = 30 days;
    uint16 private constant BURN_BPS = 500;
    uint256 private constant BURNED = 5_000 ether;
    uint256 private constant TO_TREASURY = 95_000 ether;

    function test_fork_transferHasNoFeeAndBurnReducesSupply() public {
        if (!_fork()) return;

        IERC20 token = IERC20(KOMP);
        address sender = makeAddr("sender");
        address recipient = makeAddr("recipient");
        uint256 amount = 1000 ether;
        deal(KOMP, sender, amount);

        vm.prank(sender);
        assertTrue(token.transfer(recipient, amount));
        assertEq(token.balanceOf(sender), 0);
        assertEq(token.balanceOf(recipient), amount);

        vm.prank(recipient);
        assertTrue(token.approve(sender, amount));
        uint256 supplyBefore = token.totalSupply();
        vm.prank(sender);
        assertTrue(token.transferFrom(recipient, sender, amount));
        assertEq(token.balanceOf(sender), amount);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.totalSupply(), supplyBefore);

        vm.prank(sender);
        (bool burned,) = KOMP.call(abi.encodeWithSignature("burn(uint256)", amount));
        assertTrue(burned);
        assertEq(token.balanceOf(sender), 0);
        assertEq(token.totalSupply(), supplyBefore - amount);
    }

    function test_fork_subscribeSplitsOneMonth() public {
        if (!_fork()) return;

        address treasury = makeAddr("treasury");
        KompPay pay = new KompPay(KOMP, treasury, makeAddr("owner"), BURN_BPS);
        address payer = makeAddr("payer");
        deal(KOMP, payer, PRICE);

        vm.prank(payer);
        IERC20(KOMP).approve(address(pay), PRICE);

        IERC20 token = IERC20(KOMP);
        uint256 supplyBefore = token.totalSupply();
        uint256 deadBefore = token.balanceOf(DEAD);
        bytes32 accountId = bytes32(uint256(1));

        vm.prank(payer);
        pay.subscribe(accountId, 1, PRICE);

        assertEq(pay.price(), PRICE);
        assertEq(token.totalSupply(), supplyBefore - BURNED);
        assertEq(token.balanceOf(treasury), TO_TREASURY);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(DEAD), deadBefore);
        assertEq(token.balanceOf(payer), 0);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
    }

    function test_fork_zeroShareSendsAllToTheTreasuryUntilTheTimelockRaisesIt() public {
        if (!_fork()) return;

        IERC20 token = IERC20(KOMP);
        address treasury = makeAddr("treasury");
        address owner = makeAddr("owner");
        KompPay pay = new KompPay(KOMP, treasury, owner, 0);
        address payer = makeAddr("payer");
        bytes32 accountId = bytes32(uint256(2));
        deal(KOMP, payer, PRICE * 2);
        vm.prank(payer);
        token.approve(address(pay), PRICE * 2);

        uint256 supplyBefore = token.totalSupply();
        vm.prank(payer);
        pay.subscribe(accountId, 1, PRICE);
        assertEq(token.totalSupply(), supplyBefore);
        assertEq(token.balanceOf(treasury), PRICE);

        vm.prank(owner);
        pay.proposeBurnBps(BURN_BPS);
        vm.warp(block.timestamp + pay.BURN_BPS_DELAY());
        vm.prank(owner);
        pay.executeBurnBps();

        vm.prank(payer);
        pay.subscribe(accountId, 1, PRICE);
        assertEq(token.totalSupply(), supplyBefore - BURNED);
        assertEq(token.balanceOf(treasury), PRICE + TO_TREASURY);
        assertEq(token.balanceOf(address(pay)), 0);
    }

    function _fork() internal returns (bool) {
        string memory rpc = vm.envOr("ROBINHOOD_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return false;
        }
        vm.createSelectFork(rpc);
        return true;
    }
}
