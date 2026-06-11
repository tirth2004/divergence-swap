// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {ILPerpMarket} from "../../src/ILPerpMarket.sol";
import {BackstopVault} from "../../src/BackstopVault.sol";
import {IndexConsumer} from "../../src/adapters/IndexConsumer.sol";
import {IDivergenceIndex} from "../../src/interfaces/IDivergenceIndex.sol";
import {MarketParams, MarketParamsLib} from "../../src/interfaces/MarketParams.sol";
import {MockDivergenceIndex} from "../harness/MockDivergenceIndex.sol";

/// A short speculator is driven under maintenance margin by an IL spike and gets liquidated.
contract LiquidationTest is Test {
    MockERC20 token;
    MockDivergenceIndex idx;
    IndexConsumer consumer;
    BackstopVault vault;
    ILPerpMarket market;

    address spec = address(0x5EC); // short
    address house = address(0x405E);
    address keeper = address(0x1EE9);

    function setUp() public {
        token = new MockERC20("USD", "USD", 18);
        idx = new MockDivergenceIndex();
        consumer = new IndexConsumer(IDivergenceIndex(address(idx)));
        vault = new BackstopVault(IERC20(address(token)));
        market = new ILPerpMarket(consumer, IERC20(address(token)), vault, MarketParamsLib.demo());
        vault.setMarket(address(market));

        token.mint(spec, 1_000_000e18);
        token.mint(house, 1_000_000e18);
        vm.prank(spec);
        token.approve(address(market), type(uint256).max);
        // house seeds the vault
        vm.startPrank(house);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(500_000e18, house);
        vm.stopPrank();
    }

    /// Short with thin margin gets liquidated after IL spikes; bonus paid, position closed.
    function test_liquidate_bonusPath() public {
        vm.prank(spec);
        uint256 id = market.openPosition(false, 100_000e18, 11_000e18); // ~9x

        // two 5%-capped IL epochs: short loses 10,000 => equity 1,000 => m = 1% < 1.25% mm
        idx.finalizeEpoch(0, 0.05e18);
        market.settleEpoch(0);
        idx.finalizeEpoch(1, 0.05e18);
        market.settleEpoch(1);

        assertLt(market.marginRatio(id), 1.25e16, "under maintenance");

        uint256 keeperBefore = token.balanceOf(keeper);
        vm.prank(keeper);
        market.liquidate(id);

        // position gone
        assertEq(market.getPosition(id).owner, address(0), "position liquidated");
        // keeper earned a bonus (2% of 11k collateral = 220, capped by equity 1000)
        assertGt(token.balanceOf(keeper) - keeperBefore, 0, "keeper got bonus");
    }

    /// Liquidating a healthy position reverts.
    function test_liquidate_healthy_reverts() public {
        vm.prank(spec);
        uint256 id = market.openPosition(false, 100_000e18, 50_000e18); // 2x, very safe
        vm.expectRevert(ILPerpMarket.PositionHealthy.selector);
        market.liquidate(id);
    }

    /// Insolvent short: shortfall is routed to the vault (J5).
    function test_liquidate_insolvent_shortfallToVault() public {
        vm.prank(spec);
        uint256 id = market.openPosition(false, 100_000e18, 10_000e18); // 10x (max)

        // three 5%-capped IL epochs: short loses 15,000 vs 10,000 collateral => insolvent
        idx.finalizeEpoch(0, 0.05e18);
        market.settleEpoch(0);
        idx.finalizeEpoch(1, 0.05e18);
        market.settleEpoch(1);
        idx.finalizeEpoch(2, 0.05e18);
        market.settleEpoch(2); // short equity = 10000 - 15000 = -5000 (insolvent)

        assertLt(market.positionEquity(id), int256(0), "insolvent");
        uint256 vaultBefore = vault.totalAssets();
        vm.prank(keeper);
        market.liquidate(id);
        assertEq(market.getPosition(id).owner, address(0), "closed");
        // vault covered the 2000 shortfall (its token balance dropped)
        assertLt(vault.totalAssets(), vaultBefore, "vault covered shortfall");
    }
}
