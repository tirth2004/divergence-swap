// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Fixed-point 1e18 helpers (unsigned and signed) on full-width mulDiv.
library WadMath {
    uint256 internal constant WAD = 1e18;

    function wmul(uint256 a, uint256 b) internal pure returns (uint256) {
        return Math.mulDiv(a, b, WAD);
    }

    function wdiv(uint256 a, uint256 b) internal pure returns (uint256) {
        return Math.mulDiv(a, WAD, b);
    }

    /// signed * signed / 1e18, sign-correct.
    function wmulInt(int256 a, int256 b) internal pure returns (int256) {
        bool neg = (a < 0) != (b < 0);
        uint256 ua = a < 0 ? uint256(-a) : uint256(a);
        uint256 ub = b < 0 ? uint256(-b) : uint256(b);
        uint256 m = Math.mulDiv(ua, ub, WAD);
        return neg ? -int256(m) : int256(m);
    }

    /// signed * 1e18 / unsigned-positive denom, sign-correct.
    function wdivInt(int256 a, uint256 b) internal pure returns (int256) {
        bool neg = a < 0;
        uint256 ua = a < 0 ? uint256(-a) : uint256(a);
        uint256 m = Math.mulDiv(ua, WAD, b);
        return neg ? -int256(m) : int256(m);
    }
}
