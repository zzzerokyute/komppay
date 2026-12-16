// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {StdUtils} from "forge-std/StdUtils.sol";
import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {KompPay} from "../src/KompPay.sol";
import {MockBurnToken} from "./mocks/MockBurnToken.sol";
import {MockToken} from "./mocks/MockToken.sol";

contract KompPayHandler is StdUtils {
    uint256 private constant PRICE = 100_000 ether;
    address private constant PAYER = address(0xCAFE);
    Vm private constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    KompPay public immutable pay;
    MockToken public immutable token;

    uint256 public paid;
    bool public expiryDecreased;

    bytes32[] internal _seen;
    mapping(bytes32 => bool) public known;
    mapping(bytes32 => uint256) public floor;

    constructor(KompPay pay_, MockToken token_) {
        pay = pay_;
        token = token_;
    }

    function subscribe(bytes32 accountId, uint8 months) external {
        months = uint8(bound(uint256(months), 1, 255));
        uint256 amount = PRICE * uint256(months);
        token.mint(PAYER, amount);
        VM.prank(PAYER);
        token.approve(address(pay), amount);

        uint256 beforeExpiry = pay.expiresAt(accountId);
        VM.prank(PAYER);
        pay.subscribe(accountId, months);
        uint256 afterExpiry = pay.expiresAt(accountId);

        if (afterExpiry < beforeExpiry) expiryDecreased = true;
        if (known[accountId] && beforeExpiry < floor[accountId]) expiryDecreased = true;
        if (!known[accountId]) {
            known[accountId] = true;
            _seen.push(accountId);
        }
        floor[accountId] = afterExpiry;
        paid += amount;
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

abstract contract KompPayInvariantTest is Test {
    KompPayHandler internal handler;
    KompPay internal pay;
    MockToken internal token;

    function _init(MockToken token_) internal {
        token = token_;
        pay = new KompPay(address(token));
        handler = new KompPayHandler(pay, token);

        bytes4[] memory selectors = new bytes4[](2);
        selectors[0] = handler.subscribe.selector;
        selectors[1] = handler.warp.selector;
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
}

contract KompPayBurnInvariantTest is KompPayInvariantTest {
    address private constant DEAD = 0x000000000000000000000000000000000000dEaD;

    function setUp() public {
        _init(new MockBurnToken());
        assertTrue(pay.burnable());
    }

    function invariant_paidMatchesSupplyDrop() public view {
        uint256 paid = handler.paid();
        uint256 burned = paid - token.totalSupply();
        assertEq(burned, paid);
        assertEq(token.balanceOf(DEAD), 0);
    }
}

contract KompPayDeadInvariantTest is KompPayInvariantTest {
    address private constant DEAD = 0x000000000000000000000000000000000000dEaD;

    function setUp() public {
        _init(new MockToken());
        assertFalse(pay.burnable());
    }

    function invariant_paidMatchesDeadBalance() public view {
        assertEq(token.balanceOf(DEAD), handler.paid());
        assertEq(token.totalSupply(), handler.paid());
    }
}
