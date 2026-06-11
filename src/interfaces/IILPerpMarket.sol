// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice The IL perpetual swap engine surface (SPECS §6.1). FROZEN.
interface IILPerpMarket {
    struct Position {
        uint256 notional; // N, quote WAD
        uint256 collateral; // posted margin, quote WAD
        bool isLong; // long IL = hedger
        int256 realizedPnl; // settled P&L not yet withdrawn
        uint256 entryCumFunding; // funding index snapshot at open
        uint64 openedEpoch; // first epoch this position is exposed to
        address owner;
    }

    // ── trading ──
    function openPosition(bool isLong, uint256 notional, uint256 collateral)
        external
        returns (uint256 positionId);
    function closePosition(uint256 positionId) external;
    function addCollateral(uint256 positionId, uint256 amount) external;
    function removeCollateral(uint256 positionId, uint256 amount) external;

    // ── keeper / automation (Reactive-callable) ──
    function accrueFunding() external;
    function settleEpoch(uint256 epochId) external;
    function liquidate(uint256 positionId) external;

    // ── views ──
    function premiumRate() external view returns (int256 piWad);
    function skew() external view returns (int256 sWad);
    function openInterest() external view returns (uint256 oiLong, uint256 oiShort);
    function positionEquity(uint256 positionId) external view returns (int256 equityWad);
    function marginRatio(uint256 positionId) external view returns (uint256 mWad);
    function getPosition(uint256 positionId) external view returns (Position memory);
    function index() external view returns (address);
}
