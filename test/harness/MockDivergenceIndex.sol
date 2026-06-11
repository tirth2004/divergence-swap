// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IDivergenceIndex} from "../../src/interfaces/IDivergenceIndex.sol";

/// @notice Test/demo stand-in for the idea-1 oracle. Lets the test set realized fractions,
///         the current epoch, divergence, and the index bps directly. Decouples idea-2 from
///         idea-1 internals and unblocks the frontend HERO panel early.
contract MockDivergenceIndex is IDivergenceIndex {
    mapping(uint256 => uint256) public frac;
    uint256 public cur; // current (unfinalized) epoch id
    uint64 public endsAtTs;
    uint256 public divg;
    uint256 public bps;
    uint8 public flags;

    error EpochNotFinalized(uint256 epochId);

    /// Finalize an epoch with a realized fraction and advance the current-epoch pointer.
    function finalizeEpoch(uint256 epochId, uint256 fractionWad) external {
        frac[epochId] = fractionWad;
        if (epochId >= cur) cur = epochId + 1;
    }

    function setDivergence(uint256 d) external {
        divg = d;
    }

    function setIndexBps(uint256 b) external {
        bps = b;
    }

    function setEndsAt(uint64 ts) external {
        endsAtTs = ts;
    }

    // ── IDivergenceIndex ──
    function getEpochLossFraction(uint256 epochId) external view returns (uint256) {
        if (epochId >= cur) revert EpochNotFinalized(epochId);
        return frac[epochId];
    }

    function currentEpoch() external view returns (uint256, uint64) {
        return (cur, endsAtTs);
    }

    function getDivergence() external view returns (uint256) {
        return divg;
    }

    function getIndexBps() external view returns (uint256, uint8) {
        return (bps, flags);
    }
}
