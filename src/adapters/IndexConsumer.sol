// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IDivergenceIndex} from "../interfaces/IDivergenceIndex.sol";

/// @notice Thin read-only wrapper around the idea-1 DivergenceIndex (SPECS §6.4).
///         The market depends on this small, swappable surface. No index math here.
contract IndexConsumer {
    IDivergenceIndex public immutable idx;

    constructor(IDivergenceIndex _idx) {
        idx = _idx;
    }

    /// Realized IL fraction for a finalized epoch, WAD.
    function realizedFraction(uint256 epoch) external view returns (uint256) {
        return idx.getEpochLossFraction(epoch);
    }

    function currentEpoch() external view returns (uint256 epochId) {
        (epochId,) = idx.currentEpoch();
    }

    function divergence() external view returns (uint256) {
        return idx.getDivergence();
    }

    /// Index level as an annualized WAD fraction (bps * 1e14), usable as a π_base anchor.
    function indexAnchorWad() external view returns (uint256) {
        (uint256 bps,) = idx.getIndexBps();
        return bps * 1e14; // bps/1e4 in WAD
    }
}
