// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {KompPay} from "../src/KompPay.sol";

contract TinyToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function burn(uint256 amount) external {
        balanceOf[msg.sender] -= amount;
        totalSupply -= amount;
    }
}

contract KompPayHalmosTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant PRICE = 100_000 ether;

    TinyToken internal coin;
    KompPay internal pay;

    function setUp() public {
        coin = new TinyToken();
        pay = new KompPay(address(coin), address(this));

        uint256 bank = PRICE * 255 * 2;
        coin.mint(address(this), bank);
        coin.approve(address(pay), type(uint256).max);
    }

    function check_burnTwoPayments(uint8 firstMonths, uint8 secondMonths, bytes32 accountId) public {
        if (firstMonths == 0 || secondMonths == 0) return;

        uint256 supplyBefore = coin.totalSupply();
        uint256 paid = PRICE * (uint256(firstMonths) + uint256(secondMonths));

        pay.subscribe(accountId, firstMonths, type(uint256).max);
        uint256 firstExpiry = pay.expiresAt(accountId);

        pay.subscribe(accountId, secondMonths, type(uint256).max);

        assert(pay.expiresAt(accountId) > firstExpiry);
        assert(coin.balanceOf(address(pay)) == 0);
        assert(supplyBefore - coin.totalSupply() == paid);
    }

    function check_applyKeepsExpiry(uint256 nextPrice, uint8 months, bytes32 accountId) public {
        if (months == 0 || nextPrice < PRICE / 2 || nextPrice > PRICE * 2) return;

        pay.subscribe(accountId, months, type(uint256).max);
        uint256 expiry = pay.expiresAt(accountId);
        pay.proposePrice(nextPrice);
        vm.warp(block.timestamp + 48 hours);
        pay.applyPrice();

        assert(pay.price() == nextPrice);
        assert(pay.expiresAt(accountId) == expiry);
        assert(pay.priceEffectiveAt() == 0);
    }

    function check_rejectOutOfBand(uint256 nextPrice) public {
        if (nextPrice >= PRICE / 2 && nextPrice <= PRICE * 2) return;

        uint256 before = pay.price();
        (bool ok,) = address(pay).call(abi.encodeWithSignature("proposePrice(uint256)", nextPrice));
        assert(!ok);
        assert(pay.price() == before);
        assert(pay.priceEffectiveAt() == 0);
    }
}
