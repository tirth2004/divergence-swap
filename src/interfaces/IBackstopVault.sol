// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice "Be the house" backstop vault (SPECS §8.1), ERC-4626-shaped. FROZEN.
interface IBackstopVault {
    function deposit(uint256 assets, address receiver) external returns (uint256 shares);
    function redeem(uint256 shares, address receiver, address owner) external returns (uint256 assets);
    function totalAssets() external view returns (uint256);
    function sharePrice() external view returns (uint256);
    // market-only hooks:
    function coverShortfall(uint256 amount) external returns (uint256 covered);
    function takeResidual(int256 residualPnlWad) external;
}
