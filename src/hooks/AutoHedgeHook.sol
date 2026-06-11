// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "../base/BaseHook.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {ILPerpMarket} from "../ILPerpMarket.sol";

/// @title AutoHedgeHook - add liquidity on Uniswap and you're auto-hedged against IL (SPECS §9).
/// @notice On afterAddLiquidity the hook opens a notional-matched LONG-IL position in the paired
///         ILPerpMarket, funded from the LP's pre-posted collateral budget (never beyond it).
///         On afterRemoveLiquidity it closes the hedge and credits the payout back to the budget.
contract AutoHedgeHook is BaseHook {
    using PoolIdLibrary for PoolKey;

    ILPerpMarket public immutable market;
    IERC20 public immutable quote;

    mapping(address => uint256) public budget; // LP pre-posted hedge collateral
    mapping(bytes32 => uint256) public hedgeOf; // lpKey => positionId

    event BudgetSet(address indexed lp, uint256 newBudget);
    event AutoHedgeOpened(bytes32 indexed lpKey, uint256 indexed positionId, uint256 notional);
    event AutoHedgeClosed(bytes32 indexed lpKey, uint256 indexed positionId, uint256 returned);

    error HedgeBudgetExceeded();

    constructor(IPoolManager _manager, ILPerpMarket _market, IERC20 _quote) BaseHook(_manager) {
        market = _market;
        quote = _quote;
        quote.approve(address(_market), type(uint256).max);
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: false,
            afterAddLiquidity: true,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: true,
            beforeSwap: false,
            afterSwap: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /// LP pre-posts collateral the hook may spend on auto-hedges (opt-in, bounded).
    function setBudget(uint256 amount) external {
        require(quote.transferFrom(msg.sender, address(this), amount), "pull");
        budget[msg.sender] += amount;
        emit BudgetSet(msg.sender, budget[msg.sender]);
    }

    function withdrawBudget(uint256 amount) external {
        budget[msg.sender] -= amount; // reverts on underflow
        require(quote.transfer(msg.sender, amount), "xfer");
        emit BudgetSet(msg.sender, budget[msg.sender]);
    }

    function _lpKey(address lp, PoolId id) internal pure returns (bytes32) {
        return keccak256(abi.encode(lp, id));
    }

    /// hookData = abi.encode(address lp, uint256 notional, uint256 collateral). Empty => no hedge.
    function _afterAddLiquidity(
        address,
        PoolKey calldata key,
        ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata hookData
    ) internal override returns (bytes4, BalanceDelta) {
        if (hookData.length == 0) return (IHooks.afterAddLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);
        (address lp, uint256 notional, uint256 collateral) = abi.decode(hookData, (address, uint256, uint256));
        if (collateral > budget[lp]) revert HedgeBudgetExceeded();

        bytes32 k = _lpKey(lp, key.toId());
        if (hedgeOf[k] != 0) {
            // already hedged: keep it simple - leave the existing hedge in place
            return (IHooks.afterAddLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);
        }
        budget[lp] -= collateral;
        uint256 positionId = market.openPosition(true, notional, collateral);
        hedgeOf[k] = positionId;
        emit AutoHedgeOpened(k, positionId, notional);
        return (IHooks.afterAddLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);
    }

    /// hookData = abi.encode(address lp, ...). Closes the LP's hedge and credits payout to budget.
    function _afterRemoveLiquidity(
        address,
        PoolKey calldata key,
        ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata hookData
    ) internal override returns (bytes4, BalanceDelta) {
        if (hookData.length == 0) return (IHooks.afterRemoveLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);
        address lp = abi.decode(hookData, (address));
        bytes32 k = _lpKey(lp, key.toId());
        uint256 positionId = hedgeOf[k];
        if (positionId == 0) return (IHooks.afterRemoveLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);

        uint256 balBefore = quote.balanceOf(address(this));
        market.closePosition(positionId);
        uint256 credited = quote.balanceOf(address(this)) - balBefore;
        budget[lp] += credited;
        delete hedgeOf[k];
        emit AutoHedgeClosed(k, positionId, credited);
        return (IHooks.afterRemoveLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);
    }
}
