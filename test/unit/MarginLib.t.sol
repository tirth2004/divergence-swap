// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MarginLib} from "../../src/libraries/MarginLib.sol";
import {PositionLib} from "../../src/libraries/PositionLib.sol";

/// W6, W7, W8, W9, W10 - equity, liquidation boundary, leverage cap, funding accounting, close-out.
contract MarginLibTest is Test {
    /// W6 - equity including a negative PnL leg.
    function test_W6_equity_negativePnl() public pure {
        // collateral 1000, realized -200, unrealized -100 => 700
        int256 e = MarginLib.equity(1000e18, -200e18, -100e18);
        assertEq(e, 700e18);
    }

    /// W7 - liquidation boundary. mm = 1.25%. N = 10000.
    function test_W7_liqBoundary() public pure {
        uint256 N = 10_000e18;
        uint256 mm = 1.25e16;
        // equity = 125 => m = 1.25% exactly => not liquidatable (m < mm is false)
        uint256 mAt = MarginLib.marginRatio(int256(125e18), N);
        assertEq(mAt, mm, "ratio exactly mm");
        assertFalse(MarginLib.liquidatable(mAt, mm), "at boundary => safe");
        // equity = 124 => m < mm => liquidatable
        uint256 mBelow = MarginLib.marginRatio(int256(124e18), N);
        assertTrue(MarginLib.liquidatable(mBelow, mm), "below boundary => liquidatable");
        // negative equity => m = 0 => liquidatable
        assertTrue(MarginLib.liquidatable(MarginLib.marginRatio(-1, N), mm), "insolvent => liquidatable");
    }

    /// W8 - leverage cap. collateral 1000, maxLev 10x => max notional 10000.
    function test_W8_leverageCap() public pure {
        assertEq(MarginLib.maxNotional(1000e18, 10e18), 10_000e18);
    }

    /// W9 - funding owed via the cumulative index equals the per-interval G3 sum.
    function test_W9_fundingCumulative() public pure {
        uint256 N = 100_000e18;
        // three intervals each adding +0.0001 to cum (pi>0)
        int256 entry = 0;
        int256 cumNow = 3 * int256(1e14); // 0.0003
        // long pays: -N*0.0003 = -30
        assertEq(PositionLib.fundingPnl(true, N, entry, cumNow), -30e18, "long pays funding");
        // short receives +30
        assertEq(PositionLib.fundingPnl(false, N, entry, cumNow), 30e18, "short receives funding");
    }

    /// W10 - close-out equity = collateral + realized + funding, floored at 0.
    function test_W10_closeoutEquity() public pure {
        // collateral 1000, realized +500 (settlement), funding -33 => 1467
        assertEq(PositionLib.closeoutEquity(1000e18, 500e18, -33e18), 1467e18);
        // wiped out: collateral 100, realized -500 => floored at 0
        assertEq(PositionLib.closeoutEquity(100e18, -500e18, 0), 0);
    }
}
