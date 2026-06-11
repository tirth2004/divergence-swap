// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {ILPerpMarket} from "../../src/ILPerpMarket.sol";
import {BackstopVault} from "../../src/BackstopVault.sol";
import {MockDivergenceIndex} from "../harness/MockDivergenceIndex.sol";

/// @notice Drives random sequences of market/vault actions for the solvency invariants.
///         A single actor (this handler) holds all tokens, so the sum of token balances across
///         {handler, market, vault} is conserved (no mint/burn after setup) - the basis for J1.
contract Handler is Test {
    MockERC20 public token;
    ILPerpMarket public market;
    BackstopVault public vault;
    MockDivergenceIndex public idx;

    uint256[] public ids; // open position ids
    uint256 public epochCursor;

    constructor(MockERC20 _t, ILPerpMarket _m, BackstopVault _v, MockDivergenceIndex _i) {
        token = _t;
        market = _m;
        vault = _v;
        idx = _i;
        token.approve(address(market), type(uint256).max);
        token.approve(address(vault), type(uint256).max);
    }

    function openLong(uint256 notional, uint256 collateral) public {
        collateral = bound(collateral, 1e18, 50_000e18);
        notional = bound(notional, 1e18, collateral * 10); // within leverage cap
        if (token.balanceOf(address(this)) < collateral) return;
        try market.openPosition(true, notional, collateral) returns (uint256 id) {
            ids.push(id);
        } catch {}
    }

    function openShort(uint256 notional, uint256 collateral) public {
        collateral = bound(collateral, 1e18, 50_000e18);
        notional = bound(notional, 1e18, collateral * 10);
        if (token.balanceOf(address(this)) < collateral) return;
        try market.openPosition(false, notional, collateral) returns (uint256 id) {
            ids.push(id);
        } catch {}
    }

    function close(uint256 seed) public {
        if (ids.length == 0) return;
        uint256 i = seed % ids.length;
        uint256 id = ids[i];
        try market.closePosition(id) {
            ids[i] = ids[ids.length - 1];
            ids.pop();
        } catch {}
    }

    function liquidate(uint256 seed) public {
        if (ids.length == 0) return;
        uint256 id = ids[seed % ids.length];
        try market.liquidate(id) {} catch {}
    }

    function accrue(uint256 dt) public {
        vm.warp(block.timestamp + bound(dt, 1, 7 days));
        try market.accrueFunding() {} catch {}
    }

    function settle(uint256 rWad) public {
        rWad = bound(rWad, 0, 0.1e18); // realized IL up to 10%
        idx.finalizeEpoch(epochCursor, rWad);
        try market.settleEpoch(epochCursor) {} catch {}
        epochCursor++;
    }

    function deposit(uint256 amount) public {
        amount = bound(amount, 1e18, 100_000e18);
        if (token.balanceOf(address(this)) < amount) return;
        try vault.deposit(amount, address(this)) {} catch {}
    }

    function idsLength() external view returns (uint256) {
        return ids.length;
    }

    function idAt(uint256 i) external view returns (uint256) {
        return ids[i];
    }
}
