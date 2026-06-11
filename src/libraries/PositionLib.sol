// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {WadMath} from "./WadMath.sol";

/// @notice Position-level funding accounting (O(1) cumulative-index pattern) and close-out equity.
library PositionLib {
    /// Funding P&L realized from the cumulative funding index (matches the G3 per-interval sum).
    /// cum increments by π·dt/Y each interval. Long pays when π>0, short receives.
    /// funding_pnl = -dir · N · (cumNow - entryCum).
    function fundingPnl(bool isLong, uint256 N, int256 entryCumWad, int256 cumNowWad)
        internal
        pure
        returns (int256)
    {
        int256 delta = cumNowWad - entryCumWad;
        int256 magNDelta = WadMath.wmulInt(int256(N), delta);
        return isLong ? -magNDelta : magNDelta;
    }

    /// Close-out equity = collateral + realizedPnl + fundingPnl. Floored at 0 (no negative payout).
    function closeoutEquity(uint256 collateral, int256 realizedPnl, int256 fundingPnlWad)
        internal
        pure
        returns (uint256)
    {
        int256 e = int256(collateral) + realizedPnl + fundingPnlWad;
        return e > 0 ? uint256(e) : 0;
    }
}
