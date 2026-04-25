import { ethers } from "ethers";
import type { GovernanceConfig, Proposal, ProposalState } from "./types.js";

const GOVERNOR_ABI = [
  "function propose(address[] targets, uint256[] values, bytes[] calldatas, string description) returns (uint256)",
  "function queue(uint256 proposalId)",
  "function execute(uint256 proposalId) payable",
  "function cancel(uint256 proposalId)",
  "function state(uint256 proposalId) view returns (uint8)",
  "function proposalVotes(uint256 proposalId) view returns (uint256 against, uint256 forVotes, uint256 abstain)",
  "function proposalDeadline(uint256 proposalId) view returns (uint256)",
  "function proposalSnapshot(uint256 proposalId) view returns (uint256)",
  "function proposalProposer(uint256 proposalId) view returns (address)",
  "event ProposalCreated(uint256 indexed proposalId, address indexed proposer, address[] targets, uint256[] values, bytes[] calldatas, uint256 voteStart, uint256 voteEnd, string description)",
  "event ProposalExecuted(uint256 indexed proposalId)",
  "event ProposalCancelled(uint256 indexed proposalId)",
];

export class GovernorClient {
  private contract: ethers.Contract;
  private provider: ethers.Provider;

  constructor(config: GovernanceConfig, signerOrProvider: ethers.Signer | ethers.Provider) {
    this.contract = new ethers.Contract(config.governorAddress, GOVERNOR_ABI, signerOrProvider);
    this.provider = "provider" in signerOrProvider
      ? (signerOrProvider as ethers.Signer).provider!
      : signerOrProvider as ethers.Provider;
  }

  async propose(
    targets: string[],
    values: bigint[],
    calldatas: string[],
    description: string
  ): Promise<bigint> {
    const tx = await this.contract.propose(targets, values, calldatas, description);
    const receipt = await tx.wait();
    if (!receipt) throw new Error("GovernorClient: no receipt");

    const iface = new ethers.Interface(GOVERNOR_ABI);
    for (const log of receipt.logs) {
      try {
        const parsed = iface.parseLog(log);
        if (parsed?.name === "ProposalCreated") {
          return parsed.args.proposalId as bigint;
        }
      } catch {}
    }
    throw new Error("GovernorClient: ProposalCreated event not found");
  }

  async queue(proposalId: bigint): Promise<void> {
    const tx = await this.contract.queue(proposalId);
    await tx.wait();
  }

  async execute(proposalId: bigint, value = 0n): Promise<void> {
    const tx = await this.contract.execute(proposalId, { value });
    await tx.wait();
  }

  async cancel(proposalId: bigint): Promise<void> {
    const tx = await this.contract.cancel(proposalId);
    await tx.wait();
  }

  async getState(proposalId: bigint): Promise<ProposalState> {
    return this.contract.state(proposalId);
  }

  async getVotes(proposalId: bigint): Promise<{ against: bigint; forVotes: bigint; abstain: bigint }> {
    const [against, forVotes, abstain] = await this.contract.proposalVotes(proposalId);
    return { against, forVotes, abstain };
  }

  /// Fetch proposals created since a given block number.
  async getProposals(fromBlock: number): Promise<Proposal[]> {
    const filter = this.contract.filters.ProposalCreated();
    const events = await this.contract.queryFilter(filter, fromBlock);

    return Promise.all(
      events.map(async (e) => {
        const parsed = this.contract.interface.parseLog(e);
        if (!parsed) throw new Error("Failed to parse event");
        const proposalId = parsed.args.proposalId as bigint;
        const state = await this.getState(proposalId);
        return {
          id: proposalId,
          proposer: parsed.args.proposer as string,
          targets: parsed.args.targets as string[],
          values: parsed.args.values as bigint[],
          calldatas: parsed.args.calldatas as string[],
          description: parsed.args.description as string,
          voteStart: parsed.args.voteStart as bigint,
          voteEnd: parsed.args.voteEnd as bigint,
          state,
        };
      })
    );
  }
}
