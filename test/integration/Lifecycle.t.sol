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

/// Phase 3 - open / accrue / settle / close lifecycle, reproducing the G5.9 worked example.
contract LifecycleTest is Test {
    MockERC20 token;
    MockDivergenceIndex idx;
    IndexConsumer consumer;
    BackstopVault vault;
    ILPerpMarket market;

    address lp = address(0xABCD); // long IL (hedger)
    address spec = address(0x5EC); // short IL (speculator)

    function setUp() public {
        token = new MockERC20("USD", "USD", 18);
        idx = new MockDivergenceIndex();
        consumer = new IndexConsumer(IDivergenceIndex(address(idx)));
        vault = new BackstopVault(IERC20(address(token)));
        market = new ILPerpMarket(consumer, IERC20(address(token)), vault, MarketParamsLib.demo());
        vault.setMarket(address(market));

        token.mint(lp, 1_000_000e18);
        token.mint(spec, 1_000_000e18);
        vm.prank(lp);
        token.approve(address(market), type(uint256).max);
        vm.prank(spec);
        token.approve(address(market), type(uint256).max);
    }

    function _openBalanced() internal returns (uint256 longId, uint256 shortId) {
        vm.prank(lp);
        longId = market.openPosition(true, 100_000e18, 20_000e18); // 5x
        vm.prank(spec);
        shortId = market.openPosition(false, 100_000e18, 20_000e18);
    }

    /// G4 - epoch settlement moves N*R from short to long.
    function test_settlement_basisPnl() public {
        (uint256 longId, uint256 shortId) = _openBalanced();
        // index finalizes epoch 0 with R = 0.5%
        idx.finalizeEpoch(0, 0.005e18);
        market.settleEpoch(0);

        // long +100k*0.5% = +500 ; short -500
        assertEq(market.positionEquity(longId), int256(20_500e18), "long +500");
        assertEq(market.positionEquity(shortId), int256(19_500e18), "short -500");
    }

    /// G3 - funding flows from longs to shorts when premium is positive.
    function test_funding_longPaysShort() public {
        (uint256 longId, uint256 shortId) = _openBalanced();
        // balanced skew => pi = piBase = 8%/yr. Advance one day and accrue.
        vm.warp(block.timestamp + 1 days);
        market.accrueFunding();

        // long funding ~ -100k * 0.08 * (1/365) = -21.9 ; short +21.9
        assertApproxEqAbs(market.positionEquity(longId), int256(20_000e18) - int256(21.9178e18), 0.1e18, "long pays");
        assertApproxEqAbs(market.positionEquity(shortId), int256(20_000e18) + int256(21.9178e18), 0.1e18, "short earns");
    }

    /// Full lifecycle: open -> settle -> close, with token conservation on the balanced book.
    function test_openSettleClose_conservation() public {
        (uint256 longId, uint256 shortId) = _openBalanced();
        idx.finalizeEpoch(0, 0.005e18);
        market.settleEpoch(0);

        uint256 lpBefore = token.balanceOf(lp);
        uint256 specBefore = token.balanceOf(spec);

        vm.prank(lp);
        market.closePosition(longId);
        vm.prank(spec);
        market.closePosition(shortId);

        // long got back 20,500 ; short got back 19,500 ; market drained to ~0
        assertEq(token.balanceOf(lp) - lpBefore, 20_500e18, "long payout");
        assertEq(token.balanceOf(spec) - specBefore, 19_500e18, "short payout");
        assertEq(token.balanceOf(address(market)), 0, "market fully drained");
    }

    /// G7 - leverage cap rejects an over-leveraged open.
    function test_leverageCap_reverts() public {
        vm.prank(lp);
        vm.expectRevert(ILPerpMarket.LeverageTooHigh.selector);
        market.openPosition(true, 100_000e18, 5_000e18); // 20x > 10x cap
    }

    /// G8 - payout cap binds: R=8% settles at the 5% cap.
    function test_payoutCap_binds() public {
        (uint256 longId,) = _openBalanced();
        idx.finalizeEpoch(0, 0.08e18); // 8% > 5% cap
        market.settleEpoch(0);
        // capped at 5% of 100k = 5000
        assertEq(market.positionEquity(longId), int256(25_000e18), "long capped at +5000");
    }
}
