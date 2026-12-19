// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {Script} from "forge-std/Script.sol";
import {KompPay} from "../src/KompPay.sol";

contract Deploy is Script {
    function run() external returns (KompPay pay) {
        address token = vm.envAddress("KOMP_TOKEN");
        address treasury = vm.envAddress("KOMP_TREASURY_SAFE");
        address owner = vm.envAddress("KOMP_OWNER_SAFE");
        uint16 burnBps = SafeCast.toUint16(vm.envOr("KOMP_BURN_BPS", uint256(0)));

        vm.startBroadcast();
        pay = new KompPay(token, treasury, owner, burnBps);
        vm.stopBroadcast();
    }
}
