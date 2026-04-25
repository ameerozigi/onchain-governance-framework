import { ethers } from "ethers";
import type { GovernanceConfig, DelegationRecord } from "./types.js";

const TOKEN_ABI = [
  "function delegate(address delegatee)",
  "function delegates(address account) view returns (address)",
  "function getVotes(address account) view returns (uint256)",
  "function getPastVotes(address account, uint256 blockNumber) view returns (uint256)",
  "event DelegateChanged(address indexed delegator, address indexed fromDelegate, address indexed toDelegate)",
  "event DelegateVotesChanged(address indexed delegate, uint256 previousBalance, uint256 newBalance)",
];

export class DelegationClient {
  private token: ethers.Contract;

  constructor(config: GovernanceConfig, signerOrProvider: ethers.Signer | ethers.Provider) {
    this.token = new ethers.Contract(config.tokenAddress, TOKEN_ABI, signerOrProvider);
  }

  async delegate(delegatee: string): Promise<ethers.TransactionReceipt> {
    const tx = await this.token.delegate(delegatee);
    const receipt = await tx.wait();
    if (!receipt) throw new Error("DelegationClient: no receipt");
    return receipt;
  }

  /// Self-delegate to activate voting weight.
  async selfDelegate(signer: ethers.Signer): Promise<ethers.TransactionReceipt> {
    const address = await signer.getAddress();
    return this.delegate(address);
  }

  async getCurrentDelegate(account: string): Promise<string> {
    return this.token.delegates(account);
  }

  async getVotingPower(account: string): Promise<bigint> {
    return this.token.getVotes(account);
  }

  async getHistoricalVotingPower(account: string, blockNumber: bigint): Promise<bigint> {
    return this.token.getPastVotes(account, blockNumber);
  }

  async getDelegationHistory(account: string, fromBlock: number): Promise<DelegationRecord[]> {
    const filter = this.token.filters.DelegateChanged(account);
    const events = await this.token.queryFilter(filter, fromBlock);

    return events.map((e) => {
      const parsed = this.token.interface.parseLog(e);
      if (!parsed) throw new Error("DelegationClient: parse error");
      return {
        delegator: parsed.args.delegator as string,
        fromDelegate: parsed.args.fromDelegate as string,
        toDelegate: parsed.args.toDelegate as string,
        blockNumber: BigInt(e.blockNumber),
      };
    });
  }
}
