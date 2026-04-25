// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {GovernorTimelockControl} from "../../src/GovernorTimelockControl.sol";
import {IGovernor} from "../../src/interfaces/IGovernor.sol";

contract GovernanceHelper is Test {
    GovernorTimelockControl public governor;

    constructor(address _governor) {
        governor = GovernorTimelockControl(_governor);
    }

    function fastForwardToVotingStart(uint256 proposalId) internal {
        uint256 snapshot = governor.proposalSnapshot(proposalId);
        vm.roll(snapshot + 1);
    }

    function fastForwardPastVotingEnd(uint256 proposalId) internal {
        uint256 deadline = governor.proposalDeadline(proposalId);
        vm.roll(deadline + 1);
    }

    function fastForwardPastTimelock() internal {
        vm.warp(block.timestamp + governor.timelock().getMinDelay() + 1);
    }

    function castVoteFor(address voter, uint256 proposalId) internal {
        vm.prank(voter);
        governor.castVote(proposalId, 1);
    }

    function castVoteAgainst(address voter, uint256 proposalId) internal {
        vm.prank(voter);
        governor.castVote(proposalId, 0);
    }

    function makeProposal(
        address proposer,
        address[] memory targets,
        uint256[] memory values,
        bytes[] memory calldatas,
        string memory description
    ) internal returns (uint256) {
        vm.prank(proposer);
        return governor.propose(targets, values, calldatas, description);
    }

    function fullCycle(
        address proposer,
        address voter,
        address[] memory targets,
        uint256[] memory values,
        bytes[] memory calldatas,
        string memory description
    ) internal returns (uint256 proposalId) {
        proposalId = makeProposal(proposer, targets, values, calldatas, description);
        fastForwardToVotingStart(proposalId);
        castVoteFor(voter, proposalId);
        fastForwardPastVotingEnd(proposalId);
        governor.queue(proposalId);
        fastForwardPastTimelock();
        governor.execute{value: 0}(proposalId);
    }
}
