// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {AutoHedgeHook} from "../../src/hooks/AutoHedgeHook.sol";
import {ILPerpMarket} from "../../src/ILPerpMarket.sol";
import {BackstopVault} from "../../src/BackstopVault.sol";
import {IndexConsumer} from "../../src/adapters/IndexConsumer.sol";
import {IDivergenceIndex} from "../../src/interfaces/IDivergenceIndex.sol";
import {MarketParams, MarketParamsLib} from "../../src/interfaces/MarketParams.sol";
import {HookMiner} from "../../src/base/HookMiner.sol";
import {MockDivergenceIndex} from "./MockDivergenceIndex.sol";

/// @notice Stands up a v4 pool with the AutoHedgeHook + the full IL-perp stack (market, vault,
///         consumer, mock index). Provides add/remove-liquidity-with-hedge helpers.
abstract contract PoolFixture is Test, Deployers {
    using PoolIdLibrary for PoolKey;

    AutoHedgeHook public hook;
    ILPerpMarket public market;
    BackstopVault public vault;
    IndexConsumer public consumer;
    MockDivergenceIndex public idx;
    MockERC20 public collateral; // hedge collateral / settlement token (USDC-like)
    PoolKey public poolKey;
    PoolId public pid;

    int24 constant TICK_SPACING = 60;

    function _deployStack() internal {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies(); // pool tokens

        collateral = new MockERC20("USD", "USD", 18);
        idx = new MockDivergenceIndex();
        consumer = new IndexConsumer(IDivergenceIndex(address(idx)));
        vault = new BackstopVault(IERC20(address(collateral)));
        market = new ILPerpMarket(consumer, IERC20(address(collateral)), vault, MarketParamsLib.demo());
        vault.setMarket(address(market));

        uint160 flags = uint160(Hooks.AFTER_ADD_LIQUIDITY_FLAG | Hooks.AFTER_REMOVE_LIQUIDITY_FLAG);
        bytes memory args = abi.encode(manager, market, IERC20(address(collateral)));
        (address hookAddr, bytes32 salt) =
            HookMiner.find(address(this), flags, type(AutoHedgeHook).creationCode, args);
        hook = new AutoHedgeHook{salt: salt}(manager, market, IERC20(address(collateral)));
        require(address(hook) == hookAddr, "hook addr");

        (poolKey,) = initPool(currency0, currency1, IHooks(address(hook)), 3000, TICK_SPACING, SQRT_PRICE_1_1);
        pid = poolKey.toId();
    }

    /// Seed the backstop vault with house liquidity so it can be the residual counterparty.
    function _seedVault(uint256 amount) internal {
        address house = address(0x405E);
        collateral.mint(house, amount);
        vm.startPrank(house);
        collateral.approve(address(vault), type(uint256).max);
        vault.deposit(amount, house);
        vm.stopPrank();
    }

    /// LP pre-posts a hedge budget to the hook.
    function _fundBudget(address lp, uint256 amount) internal {
        collateral.mint(lp, amount);
        vm.prank(lp);
        collateral.approve(address(hook), type(uint256).max);
        vm.prank(lp);
        hook.setBudget(amount);
    }

    /// Add full-range liquidity; if hedge!=0, pass hookData so the hook opens a hedge.
    function _addLiquidityWithHedge(address lp, int256 liq, uint256 notional, uint256 hedgeCollateral) internal {
        int24 lower = (TickMath.MIN_TICK / TICK_SPACING) * TICK_SPACING;
        int24 upper = (TickMath.MAX_TICK / TICK_SPACING) * TICK_SPACING;
        bytes memory hookData = abi.encode(lp, notional, hedgeCollateral);
        modifyLiquidityRouter.modifyLiquidity(
            poolKey,
            ModifyLiquidityParams({tickLower: lower, tickUpper: upper, liquidityDelta: liq, salt: 0}),
            hookData
        );
    }

    function _removeLiquidityWithHedge(address lp, int256 liq) internal {
        int24 lower = (TickMath.MIN_TICK / TICK_SPACING) * TICK_SPACING;
        int24 upper = (TickMath.MAX_TICK / TICK_SPACING) * TICK_SPACING;
        bytes memory hookData = abi.encode(lp);
        modifyLiquidityRouter.modifyLiquidity(
            poolKey,
            ModifyLiquidityParams({tickLower: lower, tickUpper: upper, liquidityDelta: liq, salt: 0}),
            hookData
        );
    }

    function _hedgeId(address lp) internal view returns (uint256) {
        return hook.hedgeOf(keccak256(abi.encode(lp, pid)));
    }
}
