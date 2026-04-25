// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {GovernorTimelockControl} from "../GovernorTimelockControl.sol";
import {VotingMath} from "../libraries/VotingMath.sol";

/// @title GovernorQuorum
/// @notice Mixin that replaces static quorum with a dynamic quorum that scales
///         with voter participation. Higher engagement → higher bar to pass,
///         preventing low-turnout governance attacks.
abstract contract GovernorQuorum is GovernorTimelockControl {
    uint256 public immutable MIN_QUORUM_BPS;
    uint256 public immutable MAX_QUORUM_BPS;

    constructor(uint256 _minQuorumBps, uint256 _maxQuorumBps) {
        require(_minQuorumBps < _maxQuorumBps, "GovernorQuorum: invalid range");
        require(_maxQuorumBps <= 10_000, "GovernorQuorum: max exceeds 100%");
        MIN_QUORUM_BPS = _minQuorumBps;
        MAX_QUORUM_BPS = _maxQuorumBps;
    }

    /// @notice Returns the quorum required given total votes cast on this proposal.
    function quorum(uint256 proposalId) public view returns (uint256) {
        (uint256 against, uint256 forVotes, uint256 abstain) = this.proposalVotes(proposalId);
        uint256 totalVotes = against + forVotes + abstain;
        uint256 snapshot = this.proposalSnapshot(proposalId);
        uint256 supply = getPastTotalSupply(snapshot);
        return VotingMath.dynamicQuorum(supply, totalVotes, MIN_QUORUM_BPS);
    }
}
