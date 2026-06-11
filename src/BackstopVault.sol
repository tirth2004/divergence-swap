// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBackstopVault} from "./interfaces/IBackstopVault.sol";

/// @notice "Be the house" backstop (SPECS §8, G9). ERC-4626-shaped share accounting over a quote
///         token. Marks its residual exposure so sharePrice reflects live risk. The paired market
///         is the only caller of coverShortfall/takeResidual.
contract BackstopVault is IBackstopVault {
    uint256 internal constant WAD = 1e18;

    IERC20 public immutable asset;
    address public market; // set once by the market at deploy

    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;
    int256 public residualPnl; // marked residual MTM (G9)

    error OnlyMarket();
    error NotSet();

    event Deposit(address indexed who, uint256 assets, uint256 shares);
    event Redeem(address indexed who, uint256 shares, uint256 assets);
    event ResidualMarked(int256 delta, int256 total);
    event ShortfallCovered(uint256 requested, uint256 covered);

    constructor(IERC20 _asset) {
        asset = _asset;
    }

    function setMarket(address _market) external {
        require(market == address(0), "set");
        market = _market;
    }

    modifier onlyMarket() {
        if (msg.sender != market) revert OnlyMarket();
        _;
    }

    /// Assets backing the vault = token balance plus marked residual P&L, floored at 0.
    function totalAssets() public view returns (uint256) {
        int256 bal = int256(asset.balanceOf(address(this))) + residualPnl;
        return bal > 0 ? uint256(bal) : 0;
    }

    function sharePrice() external view returns (uint256) {
        if (totalShares == 0) return WAD;
        return (totalAssets() * WAD) / totalShares;
    }

    function deposit(uint256 assets, address receiver) external returns (uint256 shares) {
        uint256 ta = totalAssets();
        shares = totalShares == 0 || ta == 0 ? assets : (assets * totalShares) / ta;
        require(asset.transferFrom(msg.sender, address(this), assets), "xfer");
        totalShares += shares;
        sharesOf[receiver] += shares;
        emit Deposit(receiver, assets, shares);
    }

    function redeem(uint256 shares, address receiver, address owner) external returns (uint256 assets) {
        require(sharesOf[owner] >= shares, "shares");
        assets = (shares * totalAssets()) / totalShares;
        sharesOf[owner] -= shares;
        totalShares -= shares;
        require(asset.transfer(receiver, assets), "xfer");
        emit Redeem(owner, shares, assets);
    }

    /// Market draws tokens to cover a payout shortfall. Reduces backing 1:1.
    function coverShortfall(uint256 amount) external onlyMarket returns (uint256 covered) {
        uint256 bal = asset.balanceOf(address(this));
        covered = amount > bal ? bal : amount;
        if (covered > 0) require(asset.transfer(market, covered), "xfer");
        emit ShortfallCovered(amount, covered);
    }

    /// Market marks the vault's residual exposure (funding + settlement on the residual OI).
    function takeResidual(int256 residualDeltaWad) external onlyMarket {
        residualPnl += residualDeltaWad;
        emit ResidualMarked(residualDeltaWad, residualPnl);
    }
}
