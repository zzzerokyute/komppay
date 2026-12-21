// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {Test} from "forge-std/Test.sol";
import {IKompPay} from "../src/IKompPay.sol";
import {KompPay} from "../src/KompPay.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {MockBurnToken} from "./mocks/MockBurnToken.sol";

contract DeployTest is Test {
    // vm.setEnv is process-wide and tests run in parallel, so every env case stays in this one test.
    function test_run_readsTheEnvironment() public {
        address token = address(new MockBurnToken());
        address safe = makeAddr("safe");
        vm.setEnv("KOMP_TOKEN", vm.toString(token));
        vm.setEnv("KOMP_TREASURY_SAFE", vm.toString(safe));
        vm.setEnv("KOMP_OWNER_SAFE", vm.toString(safe));
        Deploy deploy = new Deploy();

        assertFalse(vm.envExists("KOMP_BURN_BPS"), "unset KOMP_BURN_BPS to test the default");
        KompPay pay = deploy.run();
        assertEq(pay.token(), token);
        assertEq(pay.treasury(), safe);
        assertEq(pay.owner(), safe);
        assertEq(pay.burnBps(), 0);

        vm.setEnv("KOMP_BURN_BPS", "500");
        assertEq(deploy.run().burnBps(), 500);

        vm.setEnv("KOMP_BURN_BPS", "1001");
        vm.expectRevert(abi.encodeWithSelector(IKompPay.BurnBpsAboveMax.selector, 1001));
        deploy.run();

        vm.setEnv("KOMP_BURN_BPS", "66036");
        vm.expectRevert(abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 16, 66036));
        deploy.run();
    }
}
