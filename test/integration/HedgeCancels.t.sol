// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolFixture} from "../harness/PoolFixture.sol";

/// W-HERO - the proof of product. An LP adds liquidity and is auto-hedged. Across a scripted
/// IL path, the LP's pool P&L (the realized IL) and the hedge P&L cancel to within a small
/// fraction of notional. This is idea-2's V14-equivalent.
contract HedgeCancels is PoolFixture {
    address lp = address(0xA11CE);

    uint256 constant N = 100_000e18; // LP pool value / hedge notional
    uint256 constant HEDGE_COLLATERAL = 20_000e18; // 5x

    // a scripted IL path (per-epoch realized fractions, WAD) - the "PriceScenario"
    function _ilPath() internal pure returns (uint256[] memory r) {
        r = new uint256[](6);
        r[0] = 0.004e18; // 0.4%
        r[1] = 0.011e18; // 1.1%
        r[2] = 0.003e18;
        r[3] = 0.020e18; // a volatile epoch
        r[4] = 0.007e18;
        r[5] = 0.015e18;
    }

    function setUp() public {
        _deployStack();
        _seedVault(500_000e18);
        _fundBudget(lp, HEDGE_COLLATERAL);
    }

    function test_WHERO_hedgeCancelsIL() public {
        // LP adds liquidity through the hook -> auto-hedge opens a long-IL position of notional N
        _addLiquidityWithHedge(lp, 1e21, N, HEDGE_COLLATERAL);

        uint256 hedgeId = _hedgeId(lp);
        assertTrue(hedgeId != 0, "auto-hedge opened");
        assertEq(market.getPosition(hedgeId).notional, N, "hedge notional matches LP value");

        uint256[] memory r = _ilPath();
        uint256 cumIlWad;
        for (uint256 e = 0; e < r.length; e++) {
            // funding accrues between epochs (premium cost)
            vm.warp(block.timestamp + 60);
            market.accrueFunding();
            // the index finalizes this epoch's realized IL; the market settles against it
            idx.finalizeEpoch(e, r[e]);
            market.settleEpoch(e);
            // cap the IL the same way the payout caps it (G8), so pool-vs-hedge compare like-for-like
            uint256 capped = r[e] > 0.05e18 ? 0.05e18 : r[e];
            cumIlWad += capped;
        }

        // The LP's pool P&L is the realized IL it suffered: -N * cumIL.
        int256 poolPnl = -int256((N * cumIlWad) / 1e18);
        // The hedge P&L is the long position's gain over its posted collateral.
        int256 hedgePnl = market.positionEquity(hedgeId) - int256(HEDGE_COLLATERAL);

        int256 net = poolPnl + hedgePnl;
        emit log_named_int("poolPnl", poolPnl);
        emit log_named_int("hedgePnl", hedgePnl);
        emit log_named_int("net", net);

        // |net| must be a tiny fraction of notional (only the funding premium remains)
        uint256 netAbs = net < 0 ? uint256(-net) : uint256(net);
        assertLt(netAbs, N / 100, "net pool+hedge within 1% of notional (IL neutralized)");
    }

    /// Removing liquidity closes the hedge and returns collateral to the LP's budget.
    function test_removeLiquidity_closesHedge() public {
        _addLiquidityWithHedge(lp, 1e21, N, HEDGE_COLLATERAL);
        uint256 hedgeId = _hedgeId(lp);
        assertTrue(hedgeId != 0);

        // settle one profitable epoch for the hedge
        vm.warp(block.timestamp + 60);
        idx.finalizeEpoch(0, 0.01e18);
        market.settleEpoch(0);

        _removeLiquidityWithHedge(lp, -1e21);
        assertEq(_hedgeId(lp), 0, "hedge closed on remove");
        // budget credited back with the hedge payout (collateral + IL received)
        assertGt(hook.budget(lp), HEDGE_COLLATERAL, "budget grew by the IL payout");
    }
}
