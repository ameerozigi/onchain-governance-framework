import { ethers } from "ethers";
import type { GovernanceConfig } from "./types.js";

const GOVERNOR_ABI = [
  "function castVote(uint256 proposalId, uint8 support) returns (uint256)",
  "function castVoteWithReason(uint256 proposalId, uint8 support, string reason) returns (uint256)",
  "function castVoteBySig(uint256 proposalId, uint8 support, uint8 v, bytes32 r, bytes32 s) returns (uint256)",
  "function domainSeparator() view returns (bytes32)",
  "function hasVoted(uint256 proposalId, address account) view returns (bool)",
];

export type VoteSupport = "for" | "against" | "abstain";

function supportToUint8(support: VoteSupport): number {
  if (support === "against") return 0;
  if (support === "for") return 1;
  return 2;
}

export class VotingClient {
  private contract: ethers.Contract;

  constructor(config: GovernanceConfig, signer: ethers.Signer) {
    this.contract = new ethers.Contract(config.governorAddress, GOVERNOR_ABI, signer);
  }

  async castVote(proposalId: bigint, support: VoteSupport): Promise<ethers.TransactionReceipt> {
    const tx = await this.contract.castVote(proposalId, supportToUint8(support));
    const receipt = await tx.wait();
    if (!receipt) throw new Error("VotingClient: transaction receipt null");
    return receipt;
  }

  async castVoteWithReason(
    proposalId: bigint,
    support: VoteSupport,
    reason: string
  ): Promise<ethers.TransactionReceipt> {
    const tx = await this.contract.castVoteWithReason(proposalId, supportToUint8(support), reason);
    const receipt = await tx.wait();
    if (!receipt) throw new Error("VotingClient: transaction receipt null");
    return receipt;
  }

  /// Sign a vote off-chain for gasless submission by a relayer.
  /// Returns the EIP-712 signature components.
  async signVote(
    proposalId: bigint,
    support: VoteSupport,
    signer: ethers.Signer
  ): Promise<{ v: number; r: string; s: string; proposalId: bigint; support: number }> {
    const domainSeparator = await this.contract.domainSeparator();

    const BALLOT_TYPEHASH = ethers.keccak256(
      ethers.toUtf8Bytes("Ballot(uint256 proposalId,uint8 support)")
    );
    const supportUint = supportToUint8(support);
    const structHash = ethers.keccak256(
      ethers.AbiCoder.defaultAbiCoder().encode(
        ["bytes32", "uint256", "uint8"],
        [BALLOT_TYPEHASH, proposalId, supportUint]
      )
    );
    const digest = ethers.keccak256(
      ethers.concat([ethers.toUtf8Bytes("\x19\x01"), domainSeparator, structHash])
    );

    const sigBytes = await signer.signMessage(ethers.getBytes(digest));
    const sig = ethers.Signature.from(sigBytes);
    return { v: sig.v, r: sig.r, s: sig.s, proposalId, support: supportUint };
  }

  /// Submit a pre-signed vote (for relayer usage).
  async submitSignedVote(signed: Awaited<ReturnType<typeof this.signVote>>): Promise<ethers.TransactionReceipt> {
    const tx = await this.contract.castVoteBySig(
      signed.proposalId,
      signed.support,
      signed.v,
      signed.r,
      signed.s
    );
    const receipt = await tx.wait();
    if (!receipt) throw new Error("VotingClient: transaction receipt null");
    return receipt;
  }

  async hasVoted(proposalId: bigint, account: string): Promise<boolean> {
    return this.contract.hasVoted(proposalId, account);
  }
}
