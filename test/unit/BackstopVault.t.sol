// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BackstopVault} from "../../src/BackstopVault.sol";

/// W11, W12 - vault share math and shortfall coverage.
contract BackstopVaultTest is Test {
    MockERC20 token;
    BackstopVault vault;
    address alice = address(0xA11CE);
    address bob = address(0xB0B);
    address marketAddr = address(0x4A2E7);

    function setUp() public {
        token = new MockERC20("USD", "USD", 18);
        vault = new BackstopVault(IERC20(address(token)));
        vault.setMarket(marketAddr);
        token.mint(alice, 1_000_000e18);
        token.mint(bob, 1_000_000e18);
        vm.prank(alice);
        token.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        token.approve(address(vault), type(uint256).max);
    }

    /// W11 - deposit/redeem share math. First deposit 1:1; second depositor pro-rata.
    function test_W11_shareMath() public {
        vm.prank(alice);
        uint256 sA = vault.deposit(100e18, alice);
        assertEq(sA, 100e18, "first deposit 1:1");
        assertEq(vault.sharePrice(), 1e18, "share price 1.0");

        vm.prank(bob);
        uint256 sB = vault.deposit(50e18, bob);
        assertEq(sB, 50e18, "second deposit pro-rata at price 1.0");
        assertEq(vault.totalAssets(), 150e18);

        // alice redeems all
        vm.prank(alice);
        uint256 got = vault.redeem(sA, alice, alice);
        assertEq(got, 100e18, "redeem returns assets");
    }

    /// W12 - covering a shortfall reduces assets and drops the share price.
    function test_W12_shortfallCoverage() public {
        vm.prank(alice);
        vault.deposit(100e18, alice);
        assertEq(vault.sharePrice(), 1e18);

        // market draws 40 to cover a shortfall
        vm.prank(marketAddr);
        uint256 covered = vault.coverShortfall(40e18);
        assertEq(covered, 40e18, "covered in full");
        assertEq(vault.totalAssets(), 60e18, "assets reduced");
        assertEq(vault.sharePrice(), 0.6e18, "share price dropped to 0.6");
    }

    /// residual marking moves the share price without a token transfer.
    function test_residualMarking() public {
        vm.prank(alice);
        vault.deposit(100e18, alice);
        // market marks a +10 residual gain
        vm.prank(marketAddr);
        vault.takeResidual(10e18);
        assertEq(vault.totalAssets(), 110e18, "marked up");
        assertEq(vault.sharePrice(), 1.1e18);
    }

    function test_onlyMarket() public {
        vm.expectRevert(BackstopVault.OnlyMarket.selector);
        vault.coverShortfall(1e18);
    }
}
