// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Consumer view of the idea-1 DivergenceIndex oracle. ABI-compatible with the idea-1
///         hook's public surface. We only read; we never re-derive IL here.
interface IDivergenceIndex {
    /// Finalized realized loss fraction for a settled epoch, WAD. Reverts if not finalized.
    function getEpochLossFraction(uint256 epochId) external view returns (uint256 fractionWad);
    /// Current epoch id and its boundary timestamp.
    function currentEpoch() external view returns (uint256 epochId, uint64 endsAt);
    /// Instantaneous |P_pool - P_ref| / P_ref, WAD.
    function getDivergence() external view returns (uint256 divergenceWad);
    /// Annualized realized LP loss as a fraction of pool value, in bps, plus status flags.
    function getIndexBps() external view returns (uint256 indexBps, uint8 flags);
}
