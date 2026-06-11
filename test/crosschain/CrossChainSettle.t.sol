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
import {SettlementRSC, RSCTopics, IReactiveEmitter} from "../../src/crosschain/ReactiveRSCs.sol";

contract ConcreteSettlementRSC is SettlementRSC {
    constructor(address m, uint256 c) SettlementRSC(m, c) {}
}

/// Mocked multi-chain settlement: an epoch finalized on "chain A" drives a Reactive callback that
/// settles the hedge on "chain B". We assert the RSC emits the right callback, then execute it.
contract CrossChainSettleTest is Test {
    MockERC20 token;
    MockDivergenceIndex idx;
    IndexConsumer consumer;
    BackstopVault vault;
    ILPerpMarket market;
    ConcreteSettlementRSC rsc;

    address lp = address(0xA11CE);
    address house = address(0x405E);
    uint256 constant DEST_CHAIN = 8453; // e.g. Base

    function setUp() public {
        token = new MockERC20("USD", "USD", 18);
        idx = new MockDivergenceIndex();
        consumer = new IndexConsumer(IDivergenceIndex(address(idx)));
        vault = new BackstopVault(IERC20(address(token)));
        market = new ILPerpMarket(consumer, IERC20(address(token)), vault, MarketParamsLib.demo());
        vault.setMarket(address(market));
        rsc = new ConcreteSettlementRSC(address(market), DEST_CHAIN);

        token.mint(lp, 1_000_000e18);
        token.mint(house, 1_000_000e18);
        vm.prank(lp);
        token.approve(address(market), type(uint256).max);
        vm.startPrank(house);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(500_000e18, house);
        vm.stopPrank();
    }

    function test_crossChain_settlementFlow() public {
        // chain A: LP opens a long hedge
        vm.prank(lp);
        uint256 id = market.openPosition(true, 100_000e18, 20_000e18);

        // chain A: idea-1 finalizes epoch 0 with 1% realized IL
        idx.finalizeEpoch(0, 0.01e18);

        // the SettlementRSC reacts to EpochFinalized and emits a cross-chain callback to the market
        vm.expectEmit(true, true, false, true);
        emit IReactiveEmitter.Callback(
            DEST_CHAIN, address(market), 400000, abi.encodeWithSignature("settleEpoch(uint256)", uint256(0))
        );
        rsc.react(1, address(idx), uint256(RSCTopics.EPOCH_FINALIZED), 0, 0, 0, "", 0, 0);

        // chain B: the Reactive runtime delivers the callback -> settle executes
        market.settleEpoch(0);
        assertEq(market.positionEquity(id), int256(21_000e18), "hedge settled cross-chain: +1% of 100k");
    }
}
