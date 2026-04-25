// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IGovernor} from "./interfaces/IGovernor.sol";
import {GovernorVotes} from "./GovernorVotes.sol";
import {VotingMath} from "./libraries/VotingMath.sol";
import {ProposalHash} from "./libraries/ProposalHash.sol";

/// @title Governor
/// @notice Core governance contract. Proposal lifecycle: Pending → Active → Succeeded/Defeated
///         → Queued → Executed. Supports EIP-712 off-chain signed votes for gasless voting.
///
///         Attack surface hardened against:
///         - Flash loan governance attacks: votes snapshot at proposalSnapshot block
///         - Vote buying: delegation cannot change after snapshot
///         - Quorum manipulation: dynamic quorum scales with participation
contract Governor is IGovernor, GovernorVotes {
    // ── EIP-712 ────────────────────────────────────────────────────────────────

    bytes32 private constant _DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant _BALLOT_TYPEHASH =
        keccak256("Ballot(uint256 proposalId,uint8 support)");

    bytes32 private immutable _domainSeparator;

    // ── Storage ────────────────────────────────────────────────────────────────

    mapping(uint256 => ProposalCore) private _proposals;
    mapping(uint256 => ProposalVote) private _proposalVotes;

    uint256 public immutable VOTING_DELAY;       // blocks before voting starts
    uint256 public immutable VOTING_PERIOD;      // blocks voting is active
    uint256 public immutable PROPOSER_THRESHOLD_BPS; // min % of supply to propose (bps)
    uint256 public immutable QUORUM_NUMERATOR_BPS;   // % of supply needed for quorum (bps)

    string public name;

    constructor(
        string memory _name,
        address _token,
        address _nftToken,
        uint256 _nftMultiplier,
        bool _quadratic,
        uint256 _votingDelay,
        uint256 _votingPeriod,
        uint256 _proposerThresholdBps,
        uint256 _quorumNumeratorBps
    ) GovernorVotes(_token, _nftToken, _nftMultiplier, _quadratic) {
        name = _name;
        VOTING_DELAY = _votingDelay;
        VOTING_PERIOD = _votingPeriod;
        PROPOSER_THRESHOLD_BPS = _proposerThresholdBps;
        QUORUM_NUMERATOR_BPS = _quorumNumeratorBps;

        _domainSeparator = keccak256(abi.encode(
            _DOMAIN_TYPEHASH,
            keccak256(bytes(_name)),
            keccak256(bytes("1")),
            block.chainid,
            address(this)
        ));
    }

    // ── Propose ────────────────────────────────────────────────────────────────

    function propose(
        address[] calldata targets,
        uint256[] calldata values,
        bytes[] calldata calldatas,
        string calldata description
    ) external returns (uint256 proposalId) {
        require(targets.length > 0, "Governor: empty proposal");
        require(targets.length == values.length && targets.length == calldatas.length, "Governor: array mismatch");
        require(targets.length <= 10, "Governor: too many actions");

        uint256 snapshot = block.number;
        uint256 totalSupply = getPastTotalSupply(snapshot);
        uint256 proposerWeight = getVotes(msg.sender, snapshot);
        uint256 threshold = VotingMath.quorumVotes(totalSupply, PROPOSER_THRESHOLD_BPS);
        require(proposerWeight >= threshold, "Governor: proposer below threshold");

        bytes32 descriptionHash = keccak256(bytes(description));
        proposalId = ProposalHash.proposalId(targets, values, calldatas, descriptionHash);
        require(_proposals[proposalId].voteStart == 0, "Governor: proposal already exists");

        uint48 voteStart = uint48(block.number + VOTING_DELAY);
        uint48 voteEnd = uint48(voteStart + VOTING_PERIOD);

        _proposals[proposalId] = ProposalCore({
            proposer: msg.sender,
            voteStart: voteStart,
            voteEnd: voteEnd,
            executed: false,
            cancelled: false
        });

        emit ProposalCreated(proposalId, msg.sender, targets, values, calldatas, voteStart, voteEnd, description);
    }

    // ── Voting ─────────────────────────────────────────────────────────────────

    function castVote(uint256 proposalId, uint8 support) external returns (uint256 weight) {
        return _castVote(proposalId, msg.sender, support, "");
    }

    function castVoteWithReason(
        uint256 proposalId,
        uint8 support,
        string calldata reason
    ) external returns (uint256 weight) {
        return _castVote(proposalId, msg.sender, support, reason);
    }

    function castVoteBySig(
        uint256 proposalId,
        uint8 support,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external returns (uint256 weight) {
        bytes32 structHash = keccak256(abi.encode(_BALLOT_TYPEHASH, proposalId, support));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", _domainSeparator, structHash));
        address voter = ecrecover(digest, v, r, s);
        require(voter != address(0), "Governor: invalid signature");
        return _castVote(proposalId, voter, support, "");
    }

    function _castVote(
        uint256 proposalId,
        address voter,
        uint8 support,
        string memory reason
    ) internal returns (uint256 weight) {
        require(state(proposalId) == ProposalState.Active, "Governor: vote not active");
        require(support <= 2, "Governor: invalid support value");

        ProposalVote storage pv = _proposalVotes[proposalId];
        require(!pv.hasVoted[voter], "Governor: already voted");

        uint256 snapshot = _proposals[proposalId].voteStart;
        weight = getVotes(voter, snapshot);
        require(weight > 0, "Governor: no voting weight");

        pv.hasVoted[voter] = true;

        if (support == 0) pv.againstVotes += weight;
        else if (support == 1) pv.forVotes += weight;
        else pv.abstainVotes += weight;

        emit VoteCast(voter, proposalId, support, weight, reason);
    }

    // ── Queue & Execute ────────────────────────────────────────────────────────

    function queue(uint256 proposalId) external virtual {
        require(state(proposalId) == ProposalState.Succeeded, "Governor: proposal not succeeded");
        _queue(proposalId);
    }

    function _queue(uint256 proposalId) internal virtual {}

    function execute(uint256 proposalId) external payable virtual {
        require(state(proposalId) == ProposalState.Queued, "Governor: proposal not queued");
        _proposals[proposalId].executed = true;
        _execute(proposalId);
        emit ProposalExecuted(proposalId);
    }

    function _execute(uint256 proposalId) internal virtual {}

    function cancel(uint256 proposalId) external {
        ProposalState s = state(proposalId);
        require(s == ProposalState.Pending || s == ProposalState.Active, "Governor: cannot cancel");
        require(msg.sender == _proposals[proposalId].proposer, "Governor: not proposer");
        _proposals[proposalId].cancelled = true;
        emit ProposalCancelled(proposalId);
    }

    // ── State machine ──────────────────────────────────────────────────────────

    function state(uint256 proposalId) public view returns (ProposalState) {
        ProposalCore storage p = _proposals[proposalId];
        require(p.voteStart > 0, "Governor: unknown proposal");

        if (p.executed) return ProposalState.Executed;
        if (p.cancelled) return ProposalState.Cancelled;

        if (block.number <= p.voteStart) return ProposalState.Pending;
        if (block.number <= p.voteEnd)  return ProposalState.Active;

        // After voting ends: check quorum and majority
        ProposalVote storage pv = _proposalVotes[proposalId];
        uint256 totalVotes = pv.forVotes + pv.againstVotes + pv.abstainVotes;
        uint256 totalSupply = getPastTotalSupply(p.voteStart);
        uint256 required = VotingMath.dynamicQuorum(totalSupply, totalVotes, QUORUM_NUMERATOR_BPS);

        if (pv.forVotes <= pv.againstVotes || totalVotes < required) return ProposalState.Defeated;

        return _timelockState(proposalId);
    }

    function _timelockState(uint256 proposalId) internal view virtual returns (ProposalState) {
        return ProposalState.Succeeded;
    }

    // ── Views ──────────────────────────────────────────────────────────────────

    function proposalVotes(uint256 proposalId)
        external view
        returns (uint256 against, uint256 forVotes, uint256 abstain)
    {
        ProposalVote storage pv = _proposalVotes[proposalId];
        return (pv.againstVotes, pv.forVotes, pv.abstainVotes);
    }

    function hasVoted(uint256 proposalId, address account) external view returns (bool) {
        return _proposalVotes[proposalId].hasVoted[account];
    }

    function proposalDeadline(uint256 proposalId) external view returns (uint256) {
        return _proposals[proposalId].voteEnd;
    }

    function proposalSnapshot(uint256 proposalId) external view returns (uint256) {
        return _proposals[proposalId].voteStart;
    }

    function proposalProposer(uint256 proposalId) external view returns (address) {
        return _proposals[proposalId].proposer;
    }

    function domainSeparator() external view returns (bytes32) {
        return _domainSeparator;
    }
}
