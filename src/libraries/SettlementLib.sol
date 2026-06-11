// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {WadMath} from "./WadMath.sol";

/// @notice (G4)(G8): epoch floating-leg settlement and the per-epoch payout cap.
library SettlementLib {
    using WadMath for uint256;

    /// (G4) settle_pnl = +dir·N·R. Long receives N·R, short pays it.
    function settlePnl(bool isLong, uint256 N, uint256 rWad) internal pure returns (int256) {
        uint256 mag = N.wmul(rWad);
        return isLong ? int256(mag) : -int256(mag);
    }

    /// (G8) cap the long payout to N·capFrac per epoch; return the uncovered overflow.
    function cappedPayout(uint256 N, uint256 rWad, uint256 capFracWad)
        internal
        pure
        returns (uint256 longPayout, uint256 overflow)
    {
        uint256 raw = N.wmul(rWad);
        uint256 cap = N.wmul(capFracWad);
        if (raw > cap) {
            longPayout = cap;
            overflow = raw - cap;
        } else {
            longPayout = raw;
            overflow = 0;
        }
    }
}
