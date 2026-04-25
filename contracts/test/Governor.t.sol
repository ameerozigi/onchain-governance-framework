// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {GovernorTimelockControl} from "../src/GovernorTimelockControl.sol";
import {Timelock} from "../src/Timelock.sol";
import {VetoGuardian} from "../src/VetoGuardian.sol";
import {IGovernor} from "../src/interfaces/IGovernor.sol";
import {GovernanceHelper} from "./helpers/GovernanceHelper.sol";

// Minimal ERC20Votes mock
contract MockToken {
    mapping(address => uint256) public balances;
    mapping(address => address) public _delegates;
    mapping(address => mapping(uint256 => uint256)) public checkpoints;
    mapping(address => uint256) public numCheckpoints;
    uint256 public totalSupply;

    function mint(address to, uint256 amount) external {
        balances[to] += amount;
        totalSupply += amount;
        _writeCheckpoint(to, balances[to]);
    }

    function delegate(address delegatee) external {
        _delegates[msg.sender] = delegatee;
    }

    function delegates(address account) external view returns (address) {
        return _delegates[account];
    }

    function getPastVotes(address account, uint256) external view returns (uint256) {
        return balances[account];
    }

    function getPastTotalSupply(uint256) external view returns (uint256) {
        return totalSupply;
    }

    function _writeCheckpoint(address account, uint256 votes) internal {
        uint256 pos = numCheckpoints[account];
        checkpoints[account][pos] = votes;
        numCheckpoints[account] = pos + 1;
    }
}

contract GovernorTest is Test {
    GovernorTimelockControl public governor;
    Timelock public timelock;
    VetoGuardian public vetoGuardian;
    MockToken public token;
    GovernanceHelper public helper;

    address public proposer = address(0x1);
    address public voter1 = address(0x2);
    address public voter2 = address(0x3);
    address public guardian = address(0x4);
    address public target = address(0x5);

    uint256 constant VOTING_DELAY = 10;
    uint256 constant VOTING_PERIOD = 50_400; // ~7 days
    uint256 constant MIN_DELAY = 2 days;

    function setUp() public {
        token = new MockToken();

        // Fund proposer and voters with tokens (1% threshold = 1e18 of 100e18 supply)
        token.mint(proposer, 2e18);  // 2% of supply — above 1% threshold
        token.mint(voter1, 40e18);
        token.mint(voter2, 20e18);

        address[] memory proposers = new address[](1);
        address[] memory executors = new address[](1);
        proposers[0] = address(0); // set later
        executors[0] = address(0); // set later

        timelock = new Timelock(MIN_DELAY, address(this), new address[](0), new address[](0));

        governor = new GovernorTimelockControl(
            "TestGovernor",
            address(token),
            address(0),
            0,
            false,
            VOTING_DELAY,
            VOTING_PERIOD,
            100,  // 1% threshold
            400,  // 4% quorum
            address(timelock)
        );

        // Grant governor proposer and executor roles on timelock
        timelock.grantRole(timelock.PROPOSER_ROLE(), address(governor));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(governor));
        timelock.grantRole(timelock.CANCELLER_ROLE(), address(governor));

        vetoGuardian = new VetoGuardian(address(governor), address(timelock), guardian);
        timelock.grantRole(timelock.CANCELLER_ROLE(), address(vetoGuardian));

        helper = new GovernanceHelper(address(governor));
    }

    function _makeSimpleProposal() internal returns (uint256, address[] memory, uint256[] memory, bytes[] memory) {
        address[] memory targets = new address[](1);
        uint256[] memory values = new uint256[](1);
        bytes[] memory calldatas = new bytes[](1);
        targets[0] = target;
        values[0] = 0;
        calldatas[0] = abi.encodeWithSignature("doSomething()");

        vm.prank(proposer);
        uint256 proposalId = governor.propose(targets, values, calldatas, "Proposal: do something");
        return (proposalId, targets, values, calldatas);
    }

    function test_propose_succeeds_with_sufficient_weight() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        assertEq(uint8(governor.state(proposalId)), uint8(IGovernor.ProposalState.Pending));
    }

    function test_propose_reverts_below_threshold() public {
        address poorVoter = address(0x99);
        token.mint(poorVoter, 1e15); // 0.001% of supply
        vm.prank(poorVoter);
        address[] memory targets = new address[](1);
        uint256[] memory values = new uint256[](1);
        bytes[] memory calldatas = new bytes[](1);
        vm.expectRevert("Governor: proposer below threshold");
        governor.propose(targets, values, calldatas, "desc");
    }

    function test_vote_active_after_delay() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        vm.roll(block.number + VOTING_DELAY + 1);
        assertEq(uint8(governor.state(proposalId)), uint8(IGovernor.ProposalState.Active));
    }

    function test_castVote_records_weight() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        vm.roll(block.number + VOTING_DELAY + 1);

        vm.prank(voter1);
        uint256 weight = governor.castVote(proposalId, 1);
        assertEq(weight, 40e18);

        (,uint256 forVotes,) = governor.proposalVotes(proposalId);
        assertEq(forVotes, 40e18);
    }

    function test_double_voting_reverts() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        vm.roll(block.number + VOTING_DELAY + 1);

        vm.prank(voter1);
        governor.castVote(proposalId, 1);

        vm.prank(voter1);
        vm.expectRevert("Governor: already voted");
        governor.castVote(proposalId, 1);
    }

    function test_proposal_succeeds_when_quorum_met_and_majority_for() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        vm.roll(block.number + VOTING_DELAY + 1);
        vm.prank(voter1);
        governor.castVote(proposalId, 1);
        vm.roll(block.number + VOTING_PERIOD + 1);
        assertEq(uint8(governor.state(proposalId)), uint8(IGovernor.ProposalState.Succeeded));
    }

    function test_proposal_defeated_when_against_majority() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        vm.roll(block.number + VOTING_DELAY + 1);
        vm.prank(voter1);
        governor.castVote(proposalId, 0); // against
        vm.roll(block.number + VOTING_PERIOD + 1);
        assertEq(uint8(governor.state(proposalId)), uint8(IGovernor.ProposalState.Defeated));
    }

    function test_castVoteBySig_validates_signature() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        vm.roll(block.number + VOTING_DELAY + 1);

        uint256 privateKey = 0xBEEF;
        address signer = vm.addr(privateKey);
        token.mint(signer, 10e18);

        bytes32 domainSep = governor.domainSeparator();
        bytes32 ballotTypehash = keccak256("Ballot(uint256 proposalId,uint8 support)");
        bytes32 structHash = keccak256(abi.encode(ballotTypehash, proposalId, uint8(1)));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSep, structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(privateKey, digest);

        uint256 weight = governor.castVoteBySig(proposalId, 1, v, r, s);
        assertEq(weight, 10e18);
    }

    function test_veto_guardian_can_cancel_queued_proposal() public {
        (uint256 proposalId,,,) = _makeSimpleProposal();
        vm.roll(block.number + VOTING_DELAY + 1);
        vm.prank(voter1);
        governor.castVote(proposalId, 1);
        vm.roll(block.number + VOTING_PERIOD + 1);

        governor.queue(proposalId);
        assertEq(uint8(governor.state(proposalId)), uint8(IGovernor.ProposalState.Queued));

        // Record in veto guardian
        vm.prank(address(governor));
        vetoGuardian.recordQueue(proposalId);

        vm.prank(guardian);
        vetoGuardian.veto(proposalId, "malicious proposal");
    }

    function test_guardian_renounce_is_permanent() public {
        vm.prank(guardian);
        vetoGuardian.renounceGuardian();
        assertTrue(vetoGuardian.guardianRenounced());

        // Now veto should fail
        vm.prank(guardian);
        vm.expectRevert("VetoGuardian: guardian renounced");
        vetoGuardian.veto(0, "irrelevant");
    }
}
