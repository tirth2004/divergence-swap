// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC6909} from "solmate/src/tokens/ERC6909.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IILPerpMarket} from "./interfaces/IILPerpMarket.sol";
import {IBackstopVault} from "./interfaces/IBackstopVault.sol";
import {MarketParams} from "./interfaces/MarketParams.sol";
import {IndexConsumer} from "./adapters/IndexConsumer.sol";
import {FundingLib} from "./libraries/FundingLib.sol";
import {SettlementLib} from "./libraries/SettlementLib.sol";
import {MarginLib} from "./libraries/MarginLib.sol";
import {PositionLib} from "./libraries/PositionLib.sol";
import {WadMath} from "./libraries/WadMath.sol";

/// @title ILPerpMarket - a perpetual swap on impermanent loss (SPECS §6).
/// @notice Long IL = hedger (pays premium, receives realized IL). Short IL = speculator.
///         Funding and epoch settlement both use O(1) cumulative-index accounting; the backstop
///         vault is the residual counterparty so the book always has a counterparty and stays
///         zero-sum across longs + shorts + vault.
contract ILPerpMarket is IILPerpMarket, ERC6909 {
    using WadMath for uint256;

    IndexConsumer public immutable consumer;
    IERC20 public immutable quote;
    IBackstopVault public immutable vault;
    MarketParams public p;

    // cumulative indices (signed WAD per unit notional)
    int256 public cumFundingWad;
    int256 public cumSettleWad; // accumulates capped realized fraction
    uint64 public lastFundingTs;

    uint256 public oiLong;
    uint256 public oiShort;

    uint256 public nextId;
    mapping(uint256 => Position) internal positions;
    mapping(uint256 => int256) internal entryCumSettle;
    mapping(uint256 => bool) public settled;

    event PositionOpened(uint256 indexed id, address indexed owner, bool isLong, uint256 notional, uint256 collateral);
    event PositionClosed(uint256 indexed id, int256 finalEquity);
    event FundingAccrued(int256 premiumRateWad, int256 skewWad);
    event EpochSettled(uint256 indexed epochId, uint256 realizedFractionWad, uint256 longPayout, uint256 fromVault);
    event Liquidation(uint256 indexed id, address indexed liquidator, uint256 bonus, uint256 shortfallToVault);
    event CollateralChanged(uint256 indexed id, int256 delta);

    error LeverageTooHigh();
    error PositionHealthy();
    error EpochNotFinalized(uint256 epochId);
    error EpochAlreadySettled(uint256 epochId);
    error NotOwner();
    error BelowMaintenance();

    constructor(IndexConsumer _consumer, IERC20 _quote, IBackstopVault _vault, MarketParams memory _p) {
        consumer = _consumer;
        quote = _quote;
        vault = _vault;
        p = _p;
        lastFundingTs = uint64(block.timestamp);
    }

    // ───────────────────────── trading ─────────────────────────

    function openPosition(bool isLong, uint256 notional, uint256 collateral)
        external
        returns (uint256 positionId)
    {
        if (notional > MarginLib.maxNotional(collateral, p.maxLeverageWad)) revert LeverageTooHigh();
        _pull(msg.sender, collateral);
        _accrue();

        positionId = ++nextId;
        positions[positionId] = Position({
            notional: notional,
            collateral: collateral,
            isLong: isLong,
            realizedPnl: 0,
            entryCumFunding: uint256(cumFundingWad), // snapshot (see _fundingPnl for signed use)
            openedEpoch: uint64(consumer.currentEpoch()),
            owner: msg.sender
        });
        entryCumSettle[positionId] = cumSettleWad;

        if (isLong) oiLong += notional;
        else oiShort += notional;

        _mint(msg.sender, positionId, 1);
        emit PositionOpened(positionId, msg.sender, isLong, notional, collateral);
    }

    function closePosition(uint256 positionId) external {
        Position memory pos = positions[positionId];
        if (pos.owner != msg.sender) revert NotOwner();
        _accrue();

        int256 eq = _equity(positionId);
        uint256 payout = eq > 0 ? uint256(eq) : 0;

        _reduceOi(pos.isLong, pos.notional);
        _burn(pos.owner, positionId, 1);
        delete positions[positionId];
        delete entryCumSettle[positionId];

        if (payout > 0) _payout(pos.owner, payout);
        emit PositionClosed(positionId, eq);
    }

    function addCollateral(uint256 positionId, uint256 amount) external {
        Position storage pos = positions[positionId];
        if (pos.owner != msg.sender) revert NotOwner();
        _pull(msg.sender, amount);
        pos.collateral += amount;
        emit CollateralChanged(positionId, int256(amount));
    }

    function removeCollateral(uint256 positionId, uint256 amount) external {
        Position storage pos = positions[positionId];
        if (pos.owner != msg.sender) revert NotOwner();
        _accrue();
        pos.collateral -= amount; // reverts on underflow
        // re-check maintenance margin (G6)
        uint256 m = MarginLib.marginRatio(_equity(positionId), pos.notional);
        if (MarginLib.liquidatable(m, p.maintMarginWad)) revert BelowMaintenance();
        _payout(msg.sender, amount);
        emit CollateralChanged(positionId, -int256(amount));
    }

    // ───────────────────────── keeper / automation ─────────────────────────

    function accrueFunding() external {
        _accrue();
    }

    function settleEpoch(uint256 epochId) external {
        if (epochId >= consumer.currentEpoch()) revert EpochNotFinalized(epochId);
        if (settled[epochId]) revert EpochAlreadySettled(epochId);

        uint256 R = consumer.realizedFraction(epochId);
        uint256 Rc = R > p.payoutCapFracWad ? p.payoutCapFracWad : R; // (G8)
        cumSettleWad += int256(Rc);

        // vault is the residual counterparty: positions net (oiLong - oiShort)*Rc, vault takes the rest
        int256 vaultDelta = WadMath.wmulInt(int256(oiShort) - int256(oiLong), int256(Rc));
        vault.takeResidual(vaultDelta);

        settled[epochId] = true;
        uint256 longPayout = oiLong.wmul(Rc);
        uint256 fromVault = oiLong > oiShort ? (oiLong - oiShort).wmul(Rc) : 0;
        emit EpochSettled(epochId, R, longPayout, fromVault);
    }

    function liquidate(uint256 positionId) external {
        Position memory pos = positions[positionId];
        if (pos.owner == address(0)) revert PositionHealthy();
        _accrue();

        int256 eq = _equity(positionId);
        uint256 m = MarginLib.marginRatio(eq, pos.notional);
        if (!MarginLib.liquidatable(m, p.maintMarginWad)) revert PositionHealthy();

        _reduceOi(pos.isLong, pos.notional);
        _burn(pos.owner, positionId, 1);
        delete positions[positionId];
        delete entryCumSettle[positionId];

        uint256 bonus;
        uint256 shortfallToVault;
        if (eq > 0) {
            uint256 eqU = uint256(eq);
            bonus = pos.collateral.wmul(p.liqBonusWad);
            if (bonus > eqU) bonus = eqU;
            if (bonus > 0) _payout(msg.sender, bonus);
            uint256 remaining = eqU - bonus;
            if (remaining > 0) _payout(pos.owner, remaining);
        } else {
            // insolvent: the vault absorbs the shortfall to keep counterparties whole
            shortfallToVault = uint256(-eq);
            vault.coverShortfall(shortfallToVault);
        }
        emit Liquidation(positionId, msg.sender, bonus, shortfallToVault);
    }

    // ───────────────────────── views ─────────────────────────

    function premiumRate() public view returns (int256) {
        return FundingLib.premiumRate(skew(), p, _anchor());
    }

    function skew() public view returns (int256) {
        return FundingLib.skew(oiLong, oiShort);
    }

    function openInterest() external view returns (uint256, uint256) {
        return (oiLong, oiShort);
    }

    function positionEquity(uint256 positionId) external view returns (int256) {
        return _equity(positionId);
    }

    function marginRatio(uint256 positionId) external view returns (uint256) {
        return MarginLib.marginRatio(_equity(positionId), positions[positionId].notional);
    }

    function getPosition(uint256 positionId) external view returns (Position memory) {
        return positions[positionId];
    }

    function index() external view returns (address) {
        return address(consumer.idx());
    }

    // ───────────────────────── internal ─────────────────────────

    function _accrue() internal {
        uint256 dt = block.timestamp - lastFundingTs;
        if (dt < p.fundingInterval) return;
        int256 pi = FundingLib.premiumRate(skew(), p, _anchor());
        int256 delta = FundingLib.fundingDelta(pi, uint64(dt));
        cumFundingWad += delta;
        // longs pay when pi>0; vault takes the residual so funding nets to zero
        int256 vaultDelta = WadMath.wmulInt(int256(oiLong) - int256(oiShort), delta);
        vault.takeResidual(vaultDelta);
        lastFundingTs = uint64(block.timestamp);
        emit FundingAccrued(pi, skew());
    }

    function _anchor() internal view returns (uint256) {
        return p.deriveAnchorFromIndex ? consumer.indexAnchorWad() : 0;
    }

    function _equity(uint256 id) internal view returns (int256) {
        Position memory pos = positions[id];
        if (pos.owner == address(0)) return 0;
        int256 fpnl = PositionLib.fundingPnl(pos.isLong, pos.notional, int256(pos.entryCumFunding), cumFundingWad);
        int256 sdelta = cumSettleWad - entryCumSettle[id];
        int256 spnl = pos.isLong
            ? WadMath.wmulInt(int256(pos.notional), sdelta)
            : -WadMath.wmulInt(int256(pos.notional), sdelta);
        return int256(pos.collateral) + pos.realizedPnl + fpnl + spnl;
    }

    function _reduceOi(bool isLong, uint256 notional) internal {
        if (isLong) oiLong -= notional;
        else oiShort -= notional;
    }

    function _pull(address from, uint256 amount) internal {
        if (amount == 0) return;
        require(quote.transferFrom(from, address(this), amount), "pull");
    }

    function _payout(address to, uint256 amount) internal {
        if (amount == 0) return;
        uint256 bal = quote.balanceOf(address(this));
        if (bal < amount) vault.coverShortfall(amount - bal);
        require(quote.transfer(to, amount), "payout");
    }
}
