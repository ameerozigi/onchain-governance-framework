// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {GovernorTimelockControl} from "../src/GovernorTimelockControl.sol";

/// @notice Example: create a proposal to update a protocol parameter.
///         Set GOVERNOR, TARGET_CONTRACT, and PRIVATE_KEY in your .env.
contract Propose is Script {
    function run() external {
        address governorAddress = vm.envAddress("GOVERNOR");
        address targetContract = vm.envAddress("TARGET_CONTRACT");
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");

        GovernorTimelockControl governor = GovernorTimelockControl(governorAddress);

        address[] memory targets = new address[](1);
        uint256[] memory values = new uint256[](1);
        bytes[] memory calldatas = new bytes[](1);

        targets[0] = targetContract;
        values[0] = 0;
        // Example: update a fee parameter to 30 bps
        calldatas[0] = abi.encodeWithSignature("setFee(uint256)", 30);

        string memory description = "GIP-1: Update protocol fee to 30 bps\n\n"
            "## Summary\nReduce fee from 50 bps to 30 bps to improve competitiveness.\n\n"
            "## Rationale\nCurrent 50 bps is above market rate. Reduction expected to increase volume by 15%.";

        vm.startBroadcast(deployerKey);
        uint256 proposalId = governor.propose(targets, values, calldatas, description);
        vm.stopBroadcast();

        console2.log("Proposal ID:", proposalId);
        console2.log("Voting starts at block:", governor.proposalSnapshot(proposalId) + 1);
        console2.log("Voting ends at block:", governor.proposalDeadline(proposalId));
    }
}
