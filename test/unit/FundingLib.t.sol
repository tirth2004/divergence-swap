// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {FundingLib} from "../../src/libraries/FundingLib.sol";
import {MarketParams, MarketParamsLib} from "../../src/interfaces/MarketParams.sol";

/// W1, W2, W3 - skew, premium clamp + sign flip, cumulative funding delta.
contract FundingLibTest is Test {
    /// W1 - skew bounds including the empty book.
    function test_W1_skew() public pure {
        assertEq(FundingLib.skew(0, 0), 0, "empty book => 0");
        assertEq(FundingLib.skew(100, 100), 0, "balanced => 0");
        assertEq(FundingLib.skew(100, 0), 1e18, "all long => +1");
        assertEq(FundingLib.skew(0, 100), -1e18, "all short => -1");
        assertEq(FundingLib.skew(70, 30), 0.4e18, "70/30 => +0.4");
    }

    /// W2 - premium clamps, and the sign flips when shorts crowd the book.
    function test_W2_premium_signFlip() public pure {
        MarketParams memory p = MarketParamsLib.demo(); // piBase 8%, lambda 10%, min -50%, max 200%
        // balanced: pi = piBase = 8%
        assertEq(FundingLib.premiumRate(0, p, 0), 0.08e18, "balanced => piBase");
        // hedgers crowded s=+0.4: pi = 0.08 + 0.10*0.4 = 0.12
        assertEq(FundingLib.premiumRate(0.4e18, p, 0), 0.12e18, "long crowd => 12%");
        // shorts crowded hard s=-1: pi = 0.08 - 0.10 = -0.02 (shorts pay longs)
        assertEq(FundingLib.premiumRate(-1e18, p, 0), -0.02e18, "short crowd => negative (sign flip)");
    }

    function test_W2_premium_clamp() public pure {
        MarketParams memory p = MarketParamsLib.demo();
        p.lambdaWad = 100e18; // huge sensitivity to force clamp
        assertEq(FundingLib.premiumRate(1e18, p, 0), p.piMaxWad, "clamps at piMax");
        assertEq(FundingLib.premiumRate(-1e18, p, 0), p.piMinWad, "clamps at piMin");
    }

    function test_W2_deriveAnchor() public pure {
        MarketParams memory p = MarketParamsLib.demo();
        p.deriveAnchorFromIndex = true;
        // base comes from anchorWad now, not piBase
        assertEq(FundingLib.premiumRate(0, p, 0.03e18), 0.03e18, "uses index anchor");
    }

    /// W3 - cumulative funding delta over an interval. pi=12%/yr over 1 day = 0.12/365.
    function test_W3_fundingDelta() public pure {
        int256 d = FundingLib.fundingDelta(0.12e18, 1 days);
        // 0.12 * 86400 / 31536000 = 0.00032876...e18
        assertApproxEqAbs(d, int256(328767123287671), 1e6, "one-day funding delta");
        // negative premium gives negative delta
        int256 dn = FundingLib.fundingDelta(-0.12e18, 1 days);
        assertEq(dn, -d, "sign carried");
    }
}
