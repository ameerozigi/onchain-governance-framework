// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Governor} from "./Governor.sol";
import {Timelock} from "./Timelock.sol";
import {IGovernor} from "./interfaces/IGovernor.sol";
import {ProposalHash} from "./libraries/ProposalHash.sol";

/// @title GovernorTimelockControl
/// @notice Extends Governor with a Timelock — queued proposals must wait the timelock delay.
contract GovernorTimelockControl is Governor {
    Timelock public immutable timelock;

    // proposalId → (targets, values, calldatas, descriptionHash) stored for execution
    mapping(uint256 => bytes32) private _timelockIds;
    mapping(uint256 => address[]) private _proposalTargets;
    mapping(uint256 => uint256[]) private _proposalValues;
    mapping(uint256 => bytes[]) private _proposalCalldatas;
    mapping(uint256 => bytes32) private _proposalDescriptionHashes;

    event TimelockChange(address oldTimelock, address newTimelock);

    constructor(
        string memory _name,
        address _token,
        address _nftToken,
        uint256 _nftMultiplier,
        bool _quadratic,
        uint256 _votingDelay,
        uint256 _votingPeriod,
        uint256 _proposerThresholdBps,
        uint256 _quorumNumeratorBps,
        address _timelock
    ) Governor(
        _name, _token, _nftToken, _nftMultiplier, _quadratic,
        _votingDelay, _votingPeriod, _proposerThresholdBps, _quorumNumeratorBps
    ) {
        timelock = Timelock(payable(_timelock));
    }

    function propose(
        address[] calldata targets,
        uint256[] calldata values,
        bytes[] calldata calldatas,
        string calldata description
    ) external override(IGovernor, Governor) returns (uint256 proposalId) {
        proposalId = Governor.propose(targets, values, calldatas, description);
        _proposalTargets[proposalId] = targets;
        _proposalValues[proposalId] = values;
        _proposalCalldatas[proposalId] = calldatas;
        _proposalDescriptionHashes[proposalId] = keccak256(bytes(description));
    }

    function _queue(uint256 proposalId) internal override {
        bytes32 descHash = _proposalDescriptionHashes[proposalId];
        bytes32 salt = ProposalHash.timelockSalt(descHash);
        bytes32 timelockId = timelock.hashOperationBatch(
            _proposalTargets[proposalId],
            _proposalValues[proposalId],
            _proposalCalldatas[proposalId],
            bytes32(0),
            salt
        );
        _timelockIds[proposalId] = timelockId;

        timelock.scheduleBatch(
            _proposalTargets[proposalId],
            _proposalValues[proposalId],
            _proposalCalldatas[proposalId],
            bytes32(0),
            salt,
            timelock.getMinDelay()
        );

        emit ProposalQueued(proposalId, block.timestamp + timelock.getMinDelay());
    }

    function _execute(uint256 proposalId) internal override {
        bytes32 descHash = _proposalDescriptionHashes[proposalId];
        bytes32 salt = ProposalHash.timelockSalt(descHash);

        timelock.executeBatch{value: msg.value}(
            _proposalTargets[proposalId],
            _proposalValues[proposalId],
            _proposalCalldatas[proposalId],
            bytes32(0),
            salt
        );
    }

    function _timelockState(uint256 proposalId) internal view override returns (ProposalState) {
        bytes32 timelockId = _timelockIds[proposalId];
        if (timelockId == bytes32(0)) return ProposalState.Succeeded;

        if (timelock.isOperationDone(timelockId)) return ProposalState.Executed;
        if (timelock.isOperationPending(timelockId)) return ProposalState.Queued;
        if (timelock.isOperationReady(timelockId)) return ProposalState.Queued;

        return ProposalState.Succeeded;
    }

    function cancelFromTimelock(uint256 proposalId) external {
        require(timelock.hasRole(timelock.CANCELLER_ROLE(), msg.sender), "GovernorTimelock: not canceller");
        bytes32 timelockId = _timelockIds[proposalId];
        require(timelockId != bytes32(0), "GovernorTimelock: not queued");
        timelock.cancel(timelockId);
        _proposalCalldatas[proposalId]; // keep data for auditability
        emit ProposalCancelled(proposalId);
    }

    function getTimelockId(uint256 proposalId) external view returns (bytes32) {
        return _timelockIds[proposalId];
    }
}
