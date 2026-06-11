// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Single source of market tunables (SPECS §6.2). All rates annualized WAD unless noted.
struct MarketParams {
    uint256 piBaseWad; // π_base anchor (or 0 to derive from idx EMA)
    uint256 lambdaWad; // λ skew sensitivity
    int256 piMinWad; // clamp lower bound (G2)
    int256 piMaxWad; // clamp upper bound (G2)
    uint64 fundingInterval; // Δt_f seconds (demo 5s, prod 3600s)
    uint256 maxLeverageWad; // (G7)
    uint256 maintMarginWad; // mm (G6)
    uint256 liqBonusWad; // liquidator bonus fraction of collateral
    uint256 payoutCapFracWad; // (G8) max payout to longs per epoch, fraction of notional
    uint64 epochSeconds; // for ef = epochSeconds / YEAR
    bool deriveAnchorFromIndex; // if true, π_base = EMA(idx.getIndexBps)
}

library MarketParamsLib {
    uint256 internal constant WAD = 1e18;

    function demo() internal pure returns (MarketParams memory) {
        return MarketParams({
            piBaseWad: 0.08e18, // 8%/yr
            lambdaWad: 0.10e18, // 10%/yr per unit skew
            piMinWad: -0.5e18,
            piMaxWad: 2e18,
            fundingInterval: 5,
            maxLeverageWad: 10e18,
            maintMarginWad: 1.25e16, // 1.25%
            liqBonusWad: 2e16, // 2% of collateral
            payoutCapFracWad: 5e16, // 5% of notional per epoch
            epochSeconds: 60,
            deriveAnchorFromIndex: false
        });
    }

    function prod() internal pure returns (MarketParams memory) {
        return MarketParams({
            piBaseWad: 0.08e18,
            lambdaWad: 0.10e18,
            piMinWad: -0.5e18,
            piMaxWad: 2e18,
            fundingInterval: 3600,
            maxLeverageWad: 10e18,
            maintMarginWad: 1.25e16,
            liqBonusWad: 2e16,
            payoutCapFracWad: 5e16,
            epochSeconds: 86400,
            deriveAnchorFromIndex: false
        });
    }
}
