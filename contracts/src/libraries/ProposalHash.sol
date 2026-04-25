// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

library ProposalHash {
    /// @dev Derives a deterministic proposal ID from proposal parameters.
    ///      Identical to how Governor Bravo and OZ Governor derive proposal IDs,
    ///      ensuring cross-tool compatibility.
    function proposalId(
        address[] memory targets,
        uint256[] memory values,
        bytes[] memory calldatas,
        bytes32 descriptionHash
    ) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(targets, values, calldatas, descriptionHash)));
    }

    /// @dev Derives a timelock operation ID from proposal calldata.
    ///      Must match what GovernorTimelockControl uses when scheduling.
    function timelockId(
        address[] memory targets,
        uint256[] memory values,
        bytes[] memory calldatas,
        bytes32 predecessor,
        bytes32 salt
    ) internal pure returns (bytes32) {
        return keccak256(abi.encode(targets, values, calldatas, predecessor, salt));
    }

    /// @dev Salt for timelock operations derived from description hash.
    ///      Prevents two proposals with same calldata from colliding in the timelock.
    function timelockSalt(bytes32 descriptionHash) internal pure returns (bytes32) {
        return descriptionHash;
    }
}
