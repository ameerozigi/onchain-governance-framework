// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

library VotingMath {
    uint256 internal constant WAD = 1e18;

    /// @dev Integer square root via Babylonian method. Used for quadratic voting.
    function sqrt(uint256 x) internal pure returns (uint256 y) {
        if (x == 0) return 0;
        uint256 z = (x + 1) / 2;
        y = x;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
    }

    /// @dev Compute quadratic voting weight: sqrt(balance / WAD) * WAD.
    ///      Prevents whale dominance while preserving proportionality for small holders.
    function quadraticWeight(uint256 tokenBalance) internal pure returns (uint256) {
        if (tokenBalance == 0) return 0;
        // Operate in WAD space: sqrt of balance-in-tokens, then scale back
        return sqrt(tokenBalance / WAD) * WAD;
    }

    /// @dev Compute combined weight: linear token votes + (nft count * multiplier).
    function combinedWeight(
        uint256 tokenVotes,
        uint256 nftCount,
        uint256 nftMultiplier,
        bool useQuadratic
    ) internal pure returns (uint256) {
        uint256 tWeight = useQuadratic ? quadraticWeight(tokenVotes) : tokenVotes;
        return tWeight + (nftCount * nftMultiplier);
    }

    /// @dev Compute delegated weight reduction when delegator balance changes.
    ///      Returns the delta to add (positive) or remove (negative) from delegatee.
    function delegationDelta(
        uint256 oldBalance,
        uint256 newBalance,
        bool useQuadratic
    ) internal pure returns (int256) {
        uint256 oldWeight = useQuadratic ? quadraticWeight(oldBalance) : oldBalance;
        uint256 newWeight = useQuadratic ? quadraticWeight(newBalance) : newBalance;
        return int256(newWeight) - int256(oldWeight);
    }

    /// @dev Compute quorum as a fraction of total supply.
    ///      quorumNumerator is in basis points (10000 = 100%).
    function quorumVotes(uint256 totalSupply, uint256 quorumNumeratorBps) internal pure returns (uint256) {
        return (totalSupply * quorumNumeratorBps) / 10_000;
    }

    /// @dev Dynamic quorum: increases if total votes cast is high (engaged community).
    ///      Base: quorumBps of supply. Scales up linearly to 2x base when participation > 30%.
    function dynamicQuorum(
        uint256 totalSupply,
        uint256 totalVotesCast,
        uint256 baseQuorumBps
    ) internal pure returns (uint256) {
        uint256 base = quorumVotes(totalSupply, baseQuorumBps);
        if (totalSupply == 0) return base;
        uint256 participationBps = (totalVotesCast * 10_000) / totalSupply;
        // Scale up to 2x base when participation >= 3000 bps (30%)
        if (participationBps >= 3_000) return base * 2;
        uint256 scale = WAD + (participationBps * WAD) / 3_000;
        return (base * scale) / WAD;
    }
}
