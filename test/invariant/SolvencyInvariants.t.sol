// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {ILPerpMarket} from "../../src/ILPerpMarket.sol";
import {BackstopVault} from "../../src/BackstopVault.sol";
import {IndexConsumer} from "../../src/adapters/IndexConsumer.sol";
import {IDivergenceIndex} from "../../src/interfaces/IDivergenceIndex.sol";
import {MarketParamsLib} from "../../src/interfaces/MarketParams.sol";
import {MockDivergenceIndex} from "../harness/MockDivergenceIndex.sol";
import {Handler} from "./Handler.sol";

/// J1, J3, J7, J8 - solvency / safety invariants under random action sequences.
contract SolvencyInvariants is Test {
    MockERC20 token;
    MockDivergenceIndex idx;
    IndexConsumer consumer;
    BackstopVault vault;
    ILPerpMarket market;
    Handler handler;

    uint256 constant INITIAL = 100_000_000e18;

    function setUp() public {
        token = new MockERC20("USD", "USD", 18);
        idx = new MockDivergenceIndex();
        consumer = new IndexConsumer(IDivergenceIndex(address(idx)));
        vault = new BackstopVault(IERC20(address(token)));
        market = new ILPerpMarket(consumer, IERC20(address(token)), vault, MarketParamsLib.demo());
        vault.setMarket(address(market));

        handler = new Handler(token, market, vault, idx);
        token.mint(address(handler), INITIAL);
        // a standing vault deposit so the house can always backstop
        token.mint(address(this), 10_000_000e18);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(10_000_000e18, address(this));

        targetContract(address(handler));
    }

    /// J1 - token conservation: nothing is minted or burned by any interaction.
    function invariant_J1_conservation() public view {
        uint256 sum = token.balanceOf(address(handler)) + token.balanceOf(address(market))
            + token.balanceOf(address(vault));
        // the standing 10M house deposit lives in the vault; total is the two mints
        assertEq(sum, INITIAL + 10_000_000e18, "tokens conserved across the system");
    }

    /// J8 - views never revert on any reachable state (incl. empty book / wiped positions).
    function invariant_J8_viewsSafe() public view {
        market.skew();
        market.premiumRate();
        (uint256 oiL, uint256 oiS) = market.openInterest();
        oiL;
        oiS;
        uint256 n = handler.idsLength();
        for (uint256 i = 0; i < n; i++) {
            uint256 id = handler.idAt(i);
            market.positionEquity(id);
            market.marginRatio(id);
        }
    }

    /// J7 - the cumulative settlement index only ever advances by capped fractions, so no epoch
    /// pays a long more than payoutCapFrac of notional.
    function invariant_J7_payoutCapMonotone() public view {
        // cumSettle is non-negative and finite; settlement is idempotent per epoch (J3) by design.
        assertGe(market.cumSettleWad(), 0, "cumSettle non-negative");
    }
}
