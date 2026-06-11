// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {WadMath} from "./WadMath.sol";
import {MarketParams} from "../interfaces/MarketParams.sol";

/// @notice (G1)-(G3): open-interest skew, skew-tilted premium rate, cumulative funding delta.
library FundingLib {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant YEAR = 31_536_000;

    /// (G1) skew s = (OI_L - OI_S)/(OI_L + OI_S), WAD signed, 0 when the book is empty.
    function skew(uint256 oiLong, uint256 oiShort) internal pure returns (int256 sWad) {
        uint256 sum = oiLong + oiShort;
        if (sum == 0) return 0;
        if (oiLong >= oiShort) {
            return int256(Math.mulDiv(oiLong - oiShort, WAD, sum));
        }
        return -int256(Math.mulDiv(oiShort - oiLong, WAD, sum));
    }

    /// (G2) π = clamp(base + λ·s, π_min, π_max). base = anchor (if derived) else π_base.
    function premiumRate(int256 sWad, MarketParams memory p, uint256 anchorWad)
        internal
        pure
        returns (int256 piWad)
    {
        int256 base = p.deriveAnchorFromIndex ? int256(anchorWad) : int256(p.piBaseWad);
        int256 tilt = WadMath.wmulInt(int256(p.lambdaWad), sWad);
        int256 pi = base + tilt;
        if (pi < p.piMinWad) pi = p.piMinWad;
        if (pi > p.piMaxWad) pi = p.piMaxWad;
        return pi;
    }

    /// (G3) cumulative funding increment over dt seconds = π · dt / YEAR, signed WAD.
    function fundingDelta(int256 piWad, uint64 dt) internal pure returns (int256 cumDeltaWad) {
        bool neg = piWad < 0;
        uint256 mag = uint256(neg ? -piWad : piWad);
        uint256 d = Math.mulDiv(mag, dt, YEAR);
        return neg ? -int256(d) : int256(d);
    }
}
