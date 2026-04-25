import { describe, it, expect } from "vitest";
import { ethers } from "ethers";
import { ProposalBuilder } from "../src/proposal.js";

describe("ProposalBuilder", () => {
  const TOKEN = "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48";
  const TARGET = "0x1f9840a85d5aF5bf1D1762F925BDADdC4201F984";
  const TREASURY = "0x2a0c0dbecc7e4d658f48e01e3fa353f44050c208";

  it("builds a single-action proposal", () => {
    const { targets, values, calldatas, description } = new ProposalBuilder("GIP-5: Update fee")
      .call(TARGET, "setFee(uint256)", [30])
      .build();

    expect(targets).toHaveLength(1);
    expect(targets[0]).toBe(TARGET);
    expect(values[0]).toBe(0n);
    expect(description).toBe("GIP-5: Update fee");
    // calldata should be 4-byte selector + 32-byte arg
    expect(calldatas[0]).toHaveLength(2 + 8 + 64);
  });

  it("builds a multi-action proposal", () => {
    const { targets, values, calldatas } = new ProposalBuilder("GIP-6: treasury + fee change")
      .tokenTransfer(TOKEN, TREASURY, ethers.parseEther("1000"))
      .call(TARGET, "setFee(uint256)", [50])
      .rawCall(TARGET, 0n, "0x12345678")
      .build();

    expect(targets).toHaveLength(3);
    expect(values).toHaveLength(3);
    expect(calldatas).toHaveLength(3);
  });

  it("computes deterministic proposal ID", () => {
    const builder = new ProposalBuilder("GIP-7: deterministic ID test")
      .call(TARGET, "setFee(uint256)", [100]);

    const id1 = builder.proposalId();
    const id2 = builder.proposalId();
    expect(id1).toBe(id2);
    expect(typeof id1).toBe("bigint");
  });

  it("rejects empty proposals", () => {
    expect(() => new ProposalBuilder("GIP-8: empty").build()).toThrow("no actions");
  });

  it("rejects proposals with more than 10 actions", () => {
    const b = new ProposalBuilder("GIP-9: too many");
    for (let i = 0; i < 11; i++) {
      b.call(TARGET, "setFee(uint256)", [i]);
    }
    expect(() => b.build()).toThrow("too many actions");
  });

  it("rejects proposals with empty description", () => {
    expect(() => new ProposalBuilder("  ")).toThrow("description required");
  });

  it("ETH transfer encodes value correctly", () => {
    const { values, calldatas } = new ProposalBuilder("GIP-10: send ETH")
      .transfer(TREASURY, ethers.parseEther("1"))
      .build();

    expect(values[0]).toBe(ethers.parseEther("1"));
    expect(calldatas[0]).toBe("0x");
  });
});
