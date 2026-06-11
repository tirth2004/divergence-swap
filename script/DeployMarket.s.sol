// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ILPerpMarket} from "../src/ILPerpMarket.sol";
import {BackstopVault} from "../src/BackstopVault.sol";
import {IndexConsumer} from "../src/adapters/IndexConsumer.sol";
import {IDivergenceIndex} from "../src/interfaces/IDivergenceIndex.sol";
import {MarketParamsLib} from "../src/interfaces/MarketParams.sol";

/// Deploys the IL-perp stack for a pool. Env: DIVERGENCE_INDEX (idea-1 hook), QUOTE_TOKEN.
contract DeployMarket is Script {
    function run() external {
        address indexAddr = vm.envAddress("DIVERGENCE_INDEX");
        IERC20 quote = IERC20(vm.envAddress("QUOTE_TOKEN"));

        vm.startBroadcast();
        IndexConsumer consumer = new IndexConsumer(IDivergenceIndex(indexAddr));
        BackstopVault vault = new BackstopVault(quote);
        ILPerpMarket market = new ILPerpMarket(consumer, quote, vault, MarketParamsLib.prod());
        vault.setMarket(address(market));

        console2.log("IndexConsumer:", address(consumer));
        console2.log("BackstopVault:", address(vault));
        console2.log("ILPerpMarket:", address(market));
        vm.stopBroadcast();
    }
}
