// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity 0.8.28;

import {MockToken} from "./MockToken.sol";

contract MockBurnFalse is MockToken {
    function burn(uint256 amount) external pure returns (bool) {
        return amount == 0;
    }
}

contract MockBurnAlwaysFalse is MockToken {
    function burn(uint256) external pure returns (bool) {
        return false;
    }
}

contract MockBurnReverts is MockToken {
    function burn(uint256 amount) external pure {
        if (amount != 0) revert("burn");
    }
}

contract MockBurnKeepsBalance is MockToken {
    function burn(uint256) external pure returns (bool) {
        return true;
    }
}

contract MockBurnShortReturn is MockToken {
    function burn(uint256) external pure {
        assembly {
            mstore(0x00, 1)
            return(0x00, 1)
        }
    }
}
