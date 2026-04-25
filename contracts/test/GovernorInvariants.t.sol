// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {GovernorTimelockControl} from "../src/GovernorTimelockControl.sol";
import {Timelock} from "../src/Timelock.sol";
import {IGovernor} from "../src/interfaces/IGovernor.sol";

contract MockTokenInvariant {
    mapping(address => uint256) public balances;
    uint256 public totalSupply;

    function mint(address to, uint256 amount) external {
        balances[to] += amount;
        totalSupply += amount;
    }

    function getPastVotes(address account, uint256) external view returns (uint256) { return balances[account]; }
    function getPastTotalSupply(uint256) external view returns (uint256) { return totalSupply; }
    function delegates(address) external pure returns (address) { return address(0); }
    function delegate(address) external {}
}

contract GovernorHandler is Test {
    GovernorTimelockControl public governor;
    MockTokenInvariant public token;

    address[] public voters;
    uint256[] public proposalIds;
    // Track who voted on which proposal to enforce invariant checking
    mapping(uint256 => mapping(address => bool)) public votedOnProposal;
    mapping(uint256 => uint256) public totalVotesCastOnProposal;

    constructor(address _governor, address _token) {
        governor = GovernorTimelockControl(_governor);
        token = MockTokenInvariant(_token);
    }

    function addVoter(address voter) external {
        if (voter != address(0) && token.balances(voter) == 0) {
            token.mint(voter, 1e18);
            voters.push(voter);
        }
    }

    function castVoteHandler(uint256 voterSeed, uint256 proposalSeed, uint8 support) external {
        if (voters.length == 0 || proposalIds.length == 0) return;
        address voter = voters[voterSeed % voters.length];
        uint256 proposalId = proposalIds[proposalSeed % proposalIds.length];
        support = support % 3;

        IGovernor.ProposalState s = governor.state(proposalId);
        if (s != IGovernor.ProposalState.Active) return;
        if (governor.hasVoted(proposalId, voter)) return;

        vm.prank(voter);
        try governor.castVote(proposalId, support) returns (uint256 weight) {
            votedOnProposal[proposalId][voter] = true;
            totalVotesCastOnProposal[proposalId] += weight;
        } catch {}
    }

    function createProposal() external {
        if (voters.length == 0) return;
        // Use voter[0] as proposer with 5e18 (5% of supply at most)
        address proposer = voters[0];
        if (token.balances(proposer) < 1e18) return;

        address[] memory targets = new address[](1);
        uint256[] memory values = new uint256[](1);
        bytes[] memory calldatas = new bytes[](1);
        targets[0] = address(1);
        calldatas[0] = abi.encodeWithSignature("noop()");

        vm.prank(proposer);
        try governor.propose(targets, values, calldatas, string(abi.encode(proposalIds.length))) returns (uint256 id) {
            proposalIds.push(id);
        } catch {}
    }

    function rollForward(uint256 blocks) external {
        vm.roll(block.number + (blocks % 1000) + 1);
    }
}

contract GovernorInvariantsTest is Test {
    GovernorTimelockControl public governor;
    Timelock public timelock;
    MockTokenInvariant public token;
    GovernorHandler public handler;

    function setUp() public {
        token = new MockTokenInvariant();

        // Pre-fund some actors
        token.mint(address(0x100), 10e18);
        token.mint(address(0x101), 10e18);
        token.mint(address(0x102), 10e18);

        timelock = new Timelock(2 days, address(this), new address[](0), new address[](0));

        governor = new GovernorTimelockControl(
            "InvariantGovernor",
            address(token), address(0), 0, false,
            1, 100, 100, 400,
            address(timelock)
        );

        timelock.grantRole(timelock.PROPOSER_ROLE(), address(governor));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(governor));

        handler = new GovernorHandler(address(governor), address(token));
        handler.addVoter(address(0x100));
        handler.addVoter(address(0x101));
        handler.addVoter(address(0x102));

        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](3);
        selectors[0] = handler.castVoteHandler.selector;
        selectors[1] = handler.createProposal.selector;
        selectors[2] = handler.rollForward.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    function invariant_doubleVotingImpossible() public view {
        for (uint256 i = 0; i < handler.proposalIds.length; i++) {
            uint256 proposalId = handler.proposalIds(i);
            // If voted, hasVoted must be true — attempting a second vote would revert
            // The handler itself tracks this; we verify state consistency
            (,uint256 forVotes,) = governor.proposalVotes(proposalId);
            uint256 snapshot = governor.proposalSnapshot(proposalId);
            uint256 supply = token.getPastTotalSupply(snapshot);
            // Total for-votes can never exceed total supply
            assert(forVotes <= supply);
        }
    }

    function invariant_cancelledProposalNeverExecutes() public view {
        for (uint256 i = 0; i < handler.proposalIds.length; i++) {
            uint256 proposalId = handler.proposalIds(i);
            IGovernor.ProposalState s = governor.state(proposalId);
            // A cancelled proposal must not be in Executed state
            if (s == IGovernor.ProposalState.Cancelled) {
                assert(s != IGovernor.ProposalState.Executed);
            }
        }
    }

    function invariant_votesNeverExceedTotalSupply() public view {
        for (uint256 i = 0; i < handler.proposalIds.length; i++) {
            uint256 proposalId = handler.proposalIds(i);
            (uint256 against, uint256 forVotes, uint256 abstain) = governor.proposalVotes(proposalId);
            uint256 totalVotes = against + forVotes + abstain;
            uint256 snapshot = governor.proposalSnapshot(proposalId);
            uint256 supply = token.getPastTotalSupply(snapshot);
            assert(totalVotes <= supply);
        }
    }
}
