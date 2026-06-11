// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title Reactive Smart Contract shapes for DivergenceSwap automation (SPECS §11).
/// @notice Event/callback shapes only. RSC internals follow the Reactive Network Workshop-7
///         template; what is pinned here is *which* event each RSC subscribes to and *which*
///         market callback it invokes, so the transport and the on-chain logic stay in sync.
///         This is the load-bearing partner integration - the README points to this file.
///
/// | RSC                 | Watches (origin chain)                  | Triggers (destination callback)            |
/// |---------------------|-----------------------------------------|--------------------------------------------|
/// | SettlementRSC       | idea-1 EpochFinalized(epochId,...)      | ILPerpMarket.settleEpoch(epochId)          |
/// | FundingRSC          | block/time cadence (cron)               | ILPerpMarket.accrueFunding()               |
/// | LiquidationRSC      | idea-1 DivergenceUpdated / margin events| ILPerpMarket.liquidate(positionId)         |
/// | CrossChainSettleRSC | idea-1 EpochFinalized on chain A        | ILPerpMarket.settleEpoch(epochId) on chain B|

/// Minimal Reactive runtime entrypoint (subset used by these RSCs).
interface IReactive {
    function react(
        uint256 chainId,
        address _contract,
        uint256 topic0,
        uint256 topic1,
        uint256 topic2,
        uint256 topic3,
        bytes calldata data,
        uint256 blockNumber,
        uint256 opCode
    ) external;
}

/// Emitted by an RSC to instruct the Reactive VM to call `target.payload` on `chainId`.
interface IReactiveEmitter {
    event Callback(uint256 indexed chainId, address indexed target, uint64 gasLimit, bytes payload);
}

/// Topics the RSCs subscribe to (must match the idea-1 hook + this market).
library RSCTopics {
    // idea-1 DivergenceIndexHook
    bytes32 internal constant EPOCH_FINALIZED = keccak256("EpochFinalized(uint256,uint256,uint256)");
    bytes32 internal constant DIVERGENCE_UPDATED = keccak256("DivergenceUpdated(uint256,bool)");
    // idea-2 ILPerpMarket
    bytes32 internal constant EPOCH_SETTLED = keccak256("EpochSettled(uint256,uint256,uint256,uint256)");
    bytes32 internal constant LIQUIDATION = keccak256("Liquidation(uint256,address,uint256,uint256)");
}

/// @notice Reference SettlementRSC: on idea-1 EpochFinalized, settle the matching epoch.
///         (Skeleton - the Reactive subscription + callback wiring is environment-specific.)
abstract contract SettlementRSC is IReactive, IReactiveEmitter {
    address public immutable market; // ILPerpMarket on the destination chain
    uint256 public immutable destChainId;

    constructor(address _market, uint256 _destChainId) {
        market = _market;
        destChainId = _destChainId;
    }

    function react(
        uint256, /*chainId*/
        address, /*_contract*/
        uint256 topic0,
        uint256 topic1, // indexed epochId
        uint256,
        uint256,
        bytes calldata,
        uint256,
        uint256
    ) external virtual {
        require(bytes32(topic0) == RSCTopics.EPOCH_FINALIZED, "topic");
        uint256 epochId = topic1;
        bytes memory payload = abi.encodeWithSignature("settleEpoch(uint256)", epochId);
        emit Callback(destChainId, market, 400000, payload);
    }
}
