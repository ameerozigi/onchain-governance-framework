import { ethers } from "ethers";
import type { ProposalAction } from "./types.js";

/// ProposalBuilder: chainable API for constructing multi-call governance proposals.
///
/// Usage:
///   const proposal = new ProposalBuilder("Update treasury parameters")
///     .transfer(TOKEN, treasury, parseEther("1000"))
///     .call(PROTOCOL, "setFee(uint256)", [30])
///     .build();
export class ProposalBuilder {
  private actions: ProposalAction[] = [];
  private readonly description: string;

  constructor(description: string) {
    if (!description.trim()) throw new Error("ProposalBuilder: description required");
    this.description = description;
  }

  /// Add a raw ETH transfer action.
  transfer(to: string, amount: bigint): this {
    this.actions.push({ target: to, value: amount, calldata: "0x" });
    return this;
  }

  /// Add an ERC-20 transfer action.
  tokenTransfer(token: string, to: string, amount: bigint): this {
    const iface = new ethers.Interface(["function transfer(address to, uint256 amount)"]);
    const calldata = iface.encodeFunctionData("transfer", [to, amount]);
    this.actions.push({ target: token, value: 0n, calldata });
    return this;
  }

  /// Add a generic contract call. abi is the function signature string, e.g. "setFee(uint256)".
  call(target: string, functionSig: string, args: unknown[]): this {
    const iface = new ethers.Interface([`function ${functionSig}`]);
    const name = functionSig.slice(0, functionSig.indexOf("("));
    const calldata = iface.encodeFunctionData(name, args);
    this.actions.push({ target, value: 0n, calldata });
    return this;
  }

  /// Add a pre-encoded calldata action.
  rawCall(target: string, value: bigint, calldata: string): this {
    this.actions.push({ target, value, calldata });
    return this;
  }

  build(): {
    targets: string[];
    values: bigint[];
    calldatas: string[];
    description: string;
  } {
    if (this.actions.length === 0) throw new Error("ProposalBuilder: no actions");
    if (this.actions.length > 10) throw new Error("ProposalBuilder: too many actions (max 10)");

    return {
      targets: this.actions.map((a) => a.target),
      values: this.actions.map((a) => a.value),
      calldatas: this.actions.map((a) => a.calldata),
      description: this.description,
    };
  }

  /// Compute the deterministic proposal ID without sending a transaction.
  proposalId(): bigint {
    const { targets, values, calldatas, description } = this.build();
    const descriptionHash = ethers.id(description);
    const encoded = ethers.AbiCoder.defaultAbiCoder().encode(
      ["address[]", "uint256[]", "bytes[]", "bytes32"],
      [targets, values, calldatas, descriptionHash]
    );
    return BigInt(ethers.keccak256(encoded));
  }
}
