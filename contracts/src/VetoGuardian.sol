// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {GovernorTimelockControl} from "./GovernorTimelockControl.sol";
import {Timelock} from "./Timelock.sol";

/// @title VetoGuardian
/// @notice Guardian can veto queued proposals within a 48-hour veto window.
///         Designed to be renounced after the protocol matures — call renounceGuardian()
///         on-chain with sufficient notice to prove progressive decentralisation.
///
///         The veto power exists only during the timelock's 48-hour veto window,
///         ensuring the community can observe queued proposals before execution.
contract VetoGuardian {
    uint256 public constant VETO_WINDOW = 48 hours;

    GovernorTimelockControl public immutable governor;
    Timelock public immutable timelock;

    address public guardian;
    bool public guardianRenounced;

    // proposalId → timestamp when the proposal was queued
    mapping(uint256 => uint256) public queuedAt;

    event ProposalVetoed(uint256 indexed proposalId, address indexed guardian, string reason);
    event GuardianTransferred(address indexed oldGuardian, address indexed newGuardian);
    event GuardianRenounced(address indexed guardian, uint256 blockNumber);

    modifier onlyGuardian() {
        require(msg.sender == guardian, "VetoGuardian: not guardian");
        require(!guardianRenounced, "VetoGuardian: guardian renounced");
        _;
    }

    constructor(address _governor, address _timelock, address _guardian) {
        governor = GovernorTimelockControl(_governor);
        timelock = Timelock(payable(_timelock));
        guardian = _guardian;
    }

    /// @notice Record when a proposal was queued so we can enforce the veto window.
    ///         Should be called by the governor when a proposal is queued.
    function recordQueue(uint256 proposalId) external {
        require(msg.sender == address(governor), "VetoGuardian: only governor");
        queuedAt[proposalId] = block.timestamp;
    }

    /// @notice Veto a queued proposal within the 48-hour veto window.
    function veto(uint256 proposalId, string calldata reason) external onlyGuardian {
        uint256 queued = queuedAt[proposalId];
        require(queued != 0, "VetoGuardian: proposal not queued");
        require(block.timestamp <= queued + VETO_WINDOW, "VetoGuardian: veto window expired");

        bytes32 timelockId = governor.getTimelockId(proposalId);
        require(timelockId != bytes32(0), "VetoGuardian: no timelock operation");

        // Cancel the operation in the timelock
        timelock.cancel(timelockId);

        emit ProposalVetoed(proposalId, guardian, reason);
    }

    /// @notice Transfer guardian role to a new address. Useful for key rotation.
    function transferGuardian(address newGuardian) external onlyGuardian {
        require(newGuardian != address(0), "VetoGuardian: zero address");
        emit GuardianTransferred(guardian, newGuardian);
        guardian = newGuardian;
    }

    /// @notice Permanently remove veto power. Irreversible.
    ///         Call this on-chain when the protocol is ready for full decentralisation.
    function renounceGuardian() external onlyGuardian {
        guardianRenounced = true;
        emit GuardianRenounced(guardian, block.number);
        guardian = address(0);
    }

    /// @notice Check whether a proposal is still within its veto window.
    function inVetoWindow(uint256 proposalId) external view returns (bool) {
        uint256 queued = queuedAt[proposalId];
        return queued != 0 && block.timestamp <= queued + VETO_WINDOW;
    }
}
