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

    function test_fork_subscribeBurnsOneMonth() public {
        string memory rpc = vm.envOr("ROBINHOOD_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }

        vm.createSelectFork(rpc);

        KompPay pay = new KompPay(KOMP);
        address payer = makeAddr("payer");
        deal(KOMP, payer, PRICE);

        vm.prank(payer);
        IERC20(KOMP).approve(address(pay), PRICE);

        IERC20 token = IERC20(KOMP);
        uint256 supplyBefore = token.totalSupply();
        uint256 deadBefore = token.balanceOf(DEAD);
        bytes32 accountId = bytes32(uint256(1));

        vm.prank(payer);
        pay.subscribe(accountId, 1);

        assertTrue(pay.burnable());
        assertEq(pay.PRICE(), PRICE);
        assertEq(token.totalSupply(), supplyBefore - PRICE);
        assertEq(token.balanceOf(address(pay)), 0);
        assertEq(token.balanceOf(DEAD), deadBefore);
        assertEq(token.balanceOf(payer), 0);
        assertEq(pay.expiresAt(accountId), block.timestamp + MONTH);
    }
}
