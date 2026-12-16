// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {KompPay} from "../src/KompPay.sol";

contract TinyToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;
    bool public immutable burns;

    constructor(bool burns_) {
        burns = burns_;
    }

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function burn(uint256 amount) external {
        require(burns, "no burn");
        balanceOf[msg.sender] -= amount;
        totalSupply -= amount;
    }
}

contract KompPayHalmosTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant PRICE = 100_000 ether;
    address private constant DEAD = 0x000000000000000000000000000000000000dEaD;

    TinyToken internal burnToken;
    TinyToken internal deadToken;
    KompPay internal burnPay;
    KompPay internal deadPay;

    function setUp() public {
        burnToken = new TinyToken(true);
        deadToken = new TinyToken(false);
        burnPay = new KompPay(address(burnToken));
        deadPay = new KompPay(address(deadToken));

        uint256 bank = PRICE * 255 * 2;
        burnToken.mint(address(this), bank);
        deadToken.mint(address(this), bank);
        burnToken.approve(address(burnPay), type(uint256).max);
        deadToken.approve(address(deadPay), type(uint256).max);

        assert(burnPay.burnable());
        assert(!deadPay.burnable());
    }

    function check_burnTwoPayments(uint8 firstMonths, uint8 secondMonths, bytes32 accountId) public {
        vm.assume(firstMonths > 0 && secondMonths > 0);
        _twoPayments(burnToken, burnPay, true, firstMonths, secondMonths, accountId);
    }

    function check_deadTwoPayments(uint8 firstMonths, uint8 secondMonths, bytes32 accountId) public {
        vm.assume(firstMonths > 0 && secondMonths > 0);
        _twoPayments(deadToken, deadPay, false, firstMonths, secondMonths, accountId);
    }

    function _twoPayments(
        TinyToken coin,
        KompPay pay,
        bool burns,
        uint8 firstMonths,
        uint8 secondMonths,
        bytes32 accountId
    ) internal {
        uint256 supplyBefore = coin.totalSupply();
        uint256 deadBefore = coin.balanceOf(DEAD);
        uint256 paid = PRICE * (uint256(firstMonths) + uint256(secondMonths));

        pay.subscribe(accountId, firstMonths);
        uint256 firstExpiry = pay.expiresAt(accountId);

        pay.subscribe(accountId, secondMonths);

        assert(pay.expiresAt(accountId) > firstExpiry);
        assert(coin.balanceOf(address(pay)) == 0);
        if (burns) {
            assert(supplyBefore - coin.totalSupply() == paid);
            assert(coin.balanceOf(DEAD) == deadBefore);
        } else {
            assert(coin.balanceOf(DEAD) - deadBefore == paid);
            assert(coin.totalSupply() == supplyBefore);
        }
    }
}
