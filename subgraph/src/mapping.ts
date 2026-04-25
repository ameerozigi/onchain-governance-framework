import { BigInt, Bytes, log } from "@graphprotocol/graph-ts";
import {
  ProposalCreated,
  ProposalExecuted,
  ProposalCancelled,
  ProposalQueued,
  VoteCast,
} from "../generated/Governor/Governor";
import {
  CallScheduled,
  CallExecuted,
  Cancelled as TimelockCancelled,
} from "../generated/Timelock/Timelock";
import { DelegateChanged } from "../generated/GovernanceToken/GovernanceToken";
import {
  Proposal,
  Vote,
  Delegate,
  DelegationEvent,
  TimelockOperation,
  GovernanceStats,
} from "../generated/schema";

function getOrCreateDelegate(address: Bytes): Delegate {
  let delegate = Delegate.load(address.toHexString());
  if (!delegate) {
    delegate = new Delegate(address.toHexString());
    delegate.address = address;
    delegate.delegatedTo = null;
    delegate.tokenBalance = BigInt.zero();
    delegate.delegatedVotingPower = BigInt.zero();
    delegate.save();

    const stats = getOrCreateStats();
    stats.totalDelegates = stats.totalDelegates.plus(BigInt.fromI32(1));
    stats.save();
  }
  return delegate;
}

function getOrCreateStats(): GovernanceStats {
  let stats = GovernanceStats.load("global");
  if (!stats) {
    stats = new GovernanceStats("global");
    stats.totalProposals = BigInt.zero();
    stats.totalVotesCast = BigInt.zero();
    stats.uniqueVoters = BigInt.zero();
    stats.totalDelegates = BigInt.zero();
    stats.save();
  }
  return stats;
}

export function handleProposalCreated(event: ProposalCreated): void {
  const proposal = new Proposal(event.params.proposalId.toHexString());
  proposal.proposalId = event.params.proposalId;
  proposal.proposer = event.params.proposer;
  proposal.targets = changetype<Bytes[]>(event.params.targets);
  proposal.values = event.params.values;
  proposal.calldatas = event.params.calldatas;
  proposal.description = event.params.description;
  proposal.descriptionHash = Bytes.fromHexString(
    event.params.description.slice(0, 66) // store hash prefix for indexing
  );
  proposal.voteStart = event.params.voteStart;
  proposal.voteEnd = event.params.voteEnd;
  proposal.state = "Pending";
  proposal.forVotes = BigInt.zero();
  proposal.againstVotes = BigInt.zero();
  proposal.abstainVotes = BigInt.zero();
  proposal.createdAtBlock = event.block.number;
  proposal.createdAtTimestamp = event.block.timestamp;
  proposal.executedAtBlock = null;
  proposal.cancelledAtBlock = null;
  proposal.queuedEta = null;
  proposal.save();

  const stats = getOrCreateStats();
  stats.totalProposals = stats.totalProposals.plus(BigInt.fromI32(1));
  stats.save();
}

export function handleVoteCast(event: VoteCast): void {
  const proposal = Proposal.load(event.params.proposalId.toHexString());
  if (!proposal) {
    log.warning("VoteCast for unknown proposal {}", [event.params.proposalId.toHexString()]);
    return;
  }

  const voteId = event.params.proposalId.toHexString() + "-" + event.params.voter.toHexString();
  const vote = new Vote(voteId);
  vote.proposal = proposal.id;
  vote.voter = event.params.voter.toHexString();
  vote.support = event.params.support;
  vote.weight = event.params.weight;
  vote.reason = event.params.reason.length > 0 ? event.params.reason : null;
  vote.transactionHash = event.transaction.hash;
  vote.blockNumber = event.block.number;
  vote.timestamp = event.block.timestamp;
  vote.save();

  if (event.params.support == 0) {
    proposal.againstVotes = proposal.againstVotes.plus(event.params.weight);
  } else if (event.params.support == 1) {
    proposal.forVotes = proposal.forVotes.plus(event.params.weight);
  } else {
    proposal.abstainVotes = proposal.abstainVotes.plus(event.params.weight);
  }
  proposal.save();

  const delegate = getOrCreateDelegate(event.params.voter);
  // Track if this is a new unique voter
  const stats = getOrCreateStats();
  stats.totalVotesCast = stats.totalVotesCast.plus(BigInt.fromI32(1));
  stats.save();
}

export function handleProposalQueued(event: ProposalQueued): void {
  const proposal = Proposal.load(event.params.proposalId.toHexString());
  if (!proposal) return;
  proposal.state = "Queued";
  proposal.queuedEta = event.params.eta;
  proposal.save();
}

export function handleProposalExecuted(event: ProposalExecuted): void {
  const proposal = Proposal.load(event.params.proposalId.toHexString());
  if (!proposal) return;
  proposal.state = "Executed";
  proposal.executedAtBlock = event.block.number;
  proposal.save();
}

export function handleProposalCancelled(event: ProposalCancelled): void {
  const proposal = Proposal.load(event.params.proposalId.toHexString());
  if (!proposal) return;
  proposal.state = "Cancelled";
  proposal.cancelledAtBlock = event.block.number;
  proposal.save();
}

export function handleDelegateChanged(event: DelegateChanged): void {
  const delegatorId = event.params.delegator.toHexString();
  const delegate = getOrCreateDelegate(event.params.delegator);
  delegate.delegatedTo = event.params.toDelegate;
  delegate.save();

  const delegationEvent = new DelegationEvent(
    event.transaction.hash.toHexString() + "-" + event.logIndex.toString()
  );
  delegationEvent.delegator = delegatorId;
  delegationEvent.fromDelegate = event.params.fromDelegate;
  delegationEvent.toDelegate = event.params.toDelegate;
  delegationEvent.blockNumber = event.block.number;
  delegationEvent.timestamp = event.block.timestamp;
  delegationEvent.save();
}

export function handleTimelockCallScheduled(event: CallScheduled): void {
  const opId = event.params.id.toHexString();
  let op = TimelockOperation.load(opId);
  if (!op) {
    op = new TimelockOperation(opId);
    op.operationId = event.params.id;
    op.status = "pending";
  }
  op.scheduledAtBlock = event.block.number;
  op.scheduledEta = event.block.timestamp.plus(event.params.delay);
  op.save();
}

export function handleTimelockCallExecuted(event: CallExecuted): void {
  const op = TimelockOperation.load(event.params.id.toHexString());
  if (!op) return;
  op.status = "done";
  op.executedAtBlock = event.block.number;
  op.save();
}

export function handleTimelockCancelled(event: TimelockCancelled): void {
  const op = TimelockOperation.load(event.params.id.toHexString());
  if (!op) return;
  op.status = "cancelled";
  op.cancelledAtBlock = event.block.number;
  op.save();
}
