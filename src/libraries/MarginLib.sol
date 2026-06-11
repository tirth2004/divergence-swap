// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {WadMath} from "./WadMath.sol";

/// @notice (G5)-(G7): equity, margin ratio, liquidation check, max notional.
library MarginLib {
    using WadMath for uint256;

    /// (G5) equity = collateral + realizedPnl + unrealized (funding + pending settlement).
    function equity(uint256 collateral, int256 realizedPnl, int256 unrealizedWad) internal pure returns (int256) {
        return int256(collateral) + realizedPnl + unrealizedWad;
    }

    /// (G5) margin ratio m = equity / N. Zero (fully liquidatable) when equity <= 0 or N == 0.
    function marginRatio(int256 equityWad, uint256 N) internal pure returns (uint256) {
        if (equityWad <= 0 || N == 0) return 0;
        return uint256(equityWad).wdiv(N);
    }

    /// (G6) liquidatable when m < mm.
    function liquidatable(uint256 mWad, uint256 mmWad) internal pure returns (bool) {
        return mWad < mmWad;
    }

    /// (G7) max notional at open = collateral · maxLeverage.
    function maxNotional(uint256 collateral, uint256 maxLevWad) internal pure returns (uint256) {
        return collateral.wmul(maxLevWad);
    }
}
