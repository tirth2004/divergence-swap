// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {SettlementLib} from "../../src/libraries/SettlementLib.sol";

/// W4, W5 - floating-leg settlement and the payout cap.
contract SettlementLibTest is Test {
    /// W4 - long receives +N·R, short pays -N·R. N=100k, R=0.5%.
    function test_W4_settlePnl() public pure {
        uint256 N = 100_000e18;
        uint256 R = 0.005e18;
        assertEq(SettlementLib.settlePnl(true, N, R), int256(500e18), "long +500");
        assertEq(SettlementLib.settlePnl(false, N, R), -int256(500e18), "short -500");
    }

    /// W5 - cap binds. N=100k, R=8%, cap=5% => payout 5000, overflow 3000.
    function test_W5_cappedPayout_binds() public pure {
        (uint256 payout, uint256 overflow) = SettlementLib.cappedPayout(100_000e18, 0.08e18, 0.05e18);
        assertEq(payout, 5_000e18, "capped at 5% of notional");
        assertEq(overflow, 3_000e18, "overflow above cap");
    }

    /// W5 - cap not binding when R below cap.
    function test_W5_cappedPayout_underCap() public pure {
        (uint256 payout, uint256 overflow) = SettlementLib.cappedPayout(100_000e18, 0.02e18, 0.05e18);
        assertEq(payout, 2_000e18, "full payout");
        assertEq(overflow, 0, "no overflow");
    }
}
