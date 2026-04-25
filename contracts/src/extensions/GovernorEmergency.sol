// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IGovernor} from "../interfaces/IGovernor.sol";
import {GovernorVotes} from "../GovernorVotes.sol";
import {VotingMath} from "../libraries/VotingMath.sol";
import {ProposalHash} from "../libraries/ProposalHash.sol";
import {Timelock} from "../Timelock.sol";

/// @title GovernorEmergency
/// @notice Fast-track emergency proposals: 5% quorum, 24-hour voting period, 1-hour timelock.
///         Reserved for critical security patches only. Requires 2-of-3 emergency council
///         co-signatures to open an emergency proposal.
contract GovernorEmergency is GovernorVotes {
    uint256 public constant EMERGENCY_QUORUM_BPS = 500;   // 5%
    uint256 public constant EMERGENCY_VOTING_PERIOD = 7200; // ~24h at 12s/block
    uint256 public constant EMERGENCY_TIMELOCK_DELAY = 1 hours;
    uint256 public constant EMERGENCY_THRESHOLD_BPS = 500; // 5% to propose

    Timelock public immutable emergencyTimelock;

    address[3] public council;
    mapping(uint256 => mapping(address => bool)) private _councilApprovals;
    mapping(uint256 => uint8) private _approvalCount;

    struct EmergencyProposal {
        address proposer;
        uint48 voteStart;
        uint48 voteEnd;
        bool executed;
        bool cancelled;
        uint256 forVotes;
        uint256 againstVotes;
        mapping(address => bool) hasVoted;
    }

    mapping(uint256 => EmergencyProposal) private _eProposals;
    mapping(uint256 => address[]) private _eTargets;
    mapping(uint256 => uint256[]) private _eValues;
    mapping(uint256 => bytes[]) private _eCalldatas;

    event EmergencyProposalCreated(uint256 indexed proposalId, address indexed proposer);
    event EmergencyVoteCast(address indexed voter, uint256 indexed proposalId, uint8 support, uint256 weight);
    event EmergencyProposalExecuted(uint256 indexed proposalId);
    event CouncilApproval(address indexed member, uint256 indexed proposalId);

    constructor(
        address _token,
        address _nftToken,
        uint256 _nftMultiplier,
        bool _quadratic,
        address _emergencyTimelock,
        address[3] memory _council
    ) GovernorVotes(_token, _nftToken, _nftMultiplier, _quadratic) {
        emergencyTimelock = Timelock(payable(_emergencyTimelock));
        council = _council;
    }

    function approveEmergency(uint256 proposalId) external {
        bool isMember = false;
        for (uint256 i = 0; i < 3; i++) {
            if (council[i] == msg.sender) { isMember = true; break; }
        }
        require(isMember, "GovernorEmergency: not council");
        require(!_councilApprovals[proposalId][msg.sender], "GovernorEmergency: already approved");
        _councilApprovals[proposalId][msg.sender] = true;
        _approvalCount[proposalId]++;
        emit CouncilApproval(msg.sender, proposalId);
    }

    function proposeEmergency(
        address[] calldata targets,
        uint256[] calldata values,
        bytes[] calldata calldatas,
        string calldata description
    ) external returns (uint256 proposalId) {
        bytes32 descHash = keccak256(bytes(description));
        proposalId = uint256(ProposalHash.proposalId(targets, values, calldatas, descHash));

        require(_approvalCount[proposalId] >= 2, "GovernorEmergency: needs 2 council approvals");
        require(_eProposals[proposalId].voteStart == 0, "GovernorEmergency: already exists");

        uint256 weight = getVotes(msg.sender, block.number);
        uint256 supply = getPastTotalSupply(block.number);
        require(weight >= VotingMath.quorumVotes(supply, EMERGENCY_THRESHOLD_BPS), "GovernorEmergency: below threshold");

        EmergencyProposal storage ep = _eProposals[proposalId];
        ep.proposer = msg.sender;
        ep.voteStart = uint48(block.number);
        ep.voteEnd = uint48(block.number + EMERGENCY_VOTING_PERIOD);

        _eTargets[proposalId] = targets;
        _eValues[proposalId] = values;
        _eCalldatas[proposalId] = calldatas;

        emit EmergencyProposalCreated(proposalId, msg.sender);
    }

    function castEmergencyVote(uint256 proposalId, uint8 support) external {
        EmergencyProposal storage ep = _eProposals[proposalId];
        require(block.number >= ep.voteStart && block.number <= ep.voteEnd, "GovernorEmergency: not active");
        require(!ep.hasVoted[msg.sender], "GovernorEmergency: already voted");
        require(support <= 1, "GovernorEmergency: invalid support");

        uint256 weight = getVotes(msg.sender, ep.voteStart);
        require(weight > 0, "GovernorEmergency: no weight");

        ep.hasVoted[msg.sender] = true;
        if (support == 1) ep.forVotes += weight;
        else ep.againstVotes += weight;

        emit EmergencyVoteCast(msg.sender, proposalId, support, weight);
    }

    function executeEmergency(uint256 proposalId) external {
        EmergencyProposal storage ep = _eProposals[proposalId];
        require(block.number > ep.voteEnd, "GovernorEmergency: voting ongoing");
        require(!ep.executed && !ep.cancelled, "GovernorEmergency: already finalised");

        uint256 supply = getPastTotalSupply(ep.voteStart);
        uint256 totalVotes = ep.forVotes + ep.againstVotes;
        require(totalVotes >= VotingMath.quorumVotes(supply, EMERGENCY_QUORUM_BPS), "GovernorEmergency: quorum not met");
        require(ep.forVotes > ep.againstVotes, "GovernorEmergency: defeated");

        ep.executed = true;
        emergencyTimelock.scheduleBatch(
            _eTargets[proposalId], _eValues[proposalId], _eCalldatas[proposalId],
            bytes32(0), keccak256(abi.encode(proposalId)), EMERGENCY_TIMELOCK_DELAY
        );
        emit EmergencyProposalExecuted(proposalId);
    }
}
