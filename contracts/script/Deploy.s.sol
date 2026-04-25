// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Timelock} from "../src/Timelock.sol";
import {GovernorTimelockControl} from "../src/GovernorTimelockControl.sol";
import {VetoGuardian} from "../src/VetoGuardian.sol";

contract Deploy is Script {
    function run() external {
        address tokenAddress = vm.envAddress("GOVERNANCE_TOKEN");
        address nftAddress = vm.envOr("NFT_TOKEN", address(0));
        address guardianAddress = vm.envAddress("GUARDIAN");
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);

        vm.startBroadcast(deployerKey);

        // 1. Deploy Timelock with deployer as initial admin (revoked after wiring)
        address[] memory emptyArr = new address[](0);
        Timelock timelock = new Timelock(2 days, deployer, emptyArr, emptyArr);
        console2.log("Timelock deployed:", address(timelock));

        // 2. Deploy Governor
        GovernorTimelockControl governor = new GovernorTimelockControl(
            "Protocol Governor",
            tokenAddress,
            nftAddress,
            100e18,    // 100 tokens per NFT
            false,     // linear voting (set true for quadratic)
            7200,      // ~24h voting delay at 12s/block
            50400,     // ~7 days voting period
            100,       // 1% threshold to propose
            400,       // 4% quorum
            address(timelock)
        );
        console2.log("Governor deployed:", address(governor));

        // 3. Grant governor roles on timelock
        timelock.grantRole(timelock.PROPOSER_ROLE(), address(governor));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(governor));
        timelock.grantRole(timelock.CANCELLER_ROLE(), address(governor));

        // 4. Deploy VetoGuardian
        VetoGuardian vetoGuardian = new VetoGuardian(address(governor), address(timelock), guardianAddress);
        timelock.grantRole(timelock.CANCELLER_ROLE(), address(vetoGuardian));
        console2.log("VetoGuardian deployed:", address(vetoGuardian));

        // 5. Revoke deployer admin role — governance is now fully autonomous
        timelock.revokeRole(timelock.ADMIN_ROLE(), deployer);
        console2.log("Deployer admin role revoked — governance is live");

        vm.stopBroadcast();

        console2.log("\n=== Deployment Summary ===");
        console2.log("Timelock:     ", address(timelock));
        console2.log("Governor:     ", address(governor));
        console2.log("VetoGuardian: ", address(vetoGuardian));
        console2.log("Guardian:     ", guardianAddress);
    }
}
