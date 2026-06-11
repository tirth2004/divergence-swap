// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AutoHedgeHook} from "../src/hooks/AutoHedgeHook.sol";
import {ILPerpMarket} from "../src/ILPerpMarket.sol";
import {HookMiner} from "../src/base/HookMiner.sol";

/// Mines a flag-valid address and deploys the AutoHedgeHook.
/// Env: POOL_MANAGER, IL_PERP_MARKET, QUOTE_TOKEN.
contract DeployHook is Script {
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    function run() external {
        IPoolManager manager = IPoolManager(vm.envAddress("POOL_MANAGER"));
        ILPerpMarket market = ILPerpMarket(vm.envAddress("IL_PERP_MARKET"));
        IERC20 quote = IERC20(vm.envAddress("QUOTE_TOKEN"));

        vm.startBroadcast();
        uint160 flags = uint160(Hooks.AFTER_ADD_LIQUIDITY_FLAG | Hooks.AFTER_REMOVE_LIQUIDITY_FLAG);
        bytes memory args = abi.encode(manager, market, quote);
        (address hookAddr, bytes32 salt) =
            HookMiner.find(CREATE2_DEPLOYER, flags, type(AutoHedgeHook).creationCode, args);
        AutoHedgeHook hook = new AutoHedgeHook{salt: salt}(manager, market, quote);
        require(address(hook) == hookAddr, "addr");
        console2.log("AutoHedgeHook:", address(hook));
        console2.logBytes32(salt);
        vm.stopBroadcast();
    }
}
