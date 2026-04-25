export enum ProposalState {
  Pending = 0,
  Active = 1,
  Cancelled = 2,
  Defeated = 3,
  Succeeded = 4,
  Queued = 5,
  Expired = 6,
  Executed = 7,
}

export interface ProposalAction {
  target: string;
  value: bigint;
  calldata: string;
}

export interface Proposal {
  id: bigint;
  proposer: string;
  targets: string[];
  values: bigint[];
  calldatas: string[];
  description: string;
  voteStart: bigint;
  voteEnd: bigint;
  state: ProposalState;
}

export interface VoteRecord {
  proposalId: bigint;
  voter: string;
  support: 0 | 1 | 2;
  weight: bigint;
  reason: string;
  transactionHash: string;
}

export interface DelegationRecord {
  delegator: string;
  fromDelegate: string;
  toDelegate: string;
  blockNumber: bigint;
}

export interface TimelockOperation {
  id: string;
  targets: string[];
  values: bigint[];
  payloads: string[];
  predecessor: string;
  salt: string;
  delay: bigint;
  timestamp: bigint;
  status: "pending" | "ready" | "done" | "cancelled";
}

export interface GovernanceConfig {
  rpcUrl: string;
  governorAddress: string;
  timelockAddress: string;
  vetoGuardianAddress?: string;
  tokenAddress: string;
}
