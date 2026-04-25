import { describe, it, expect, vi, beforeEach } from "vitest";
import { ethers } from "ethers";
import { DelegationClient } from "../src/delegation.js";
import type { GovernanceConfig } from "../src/types.js";

describe("DelegationClient", () => {
  const config: GovernanceConfig = {
    rpcUrl: "http://localhost:8545",
    governorAddress: "0x1111111111111111111111111111111111111111",
    timelockAddress: "0x2222222222222222222222222222222222222222",
    tokenAddress: "0x3333333333333333333333333333333333333333",
  };

  const DELEGATEE = "0x4444444444444444444444444444444444444444";
  const ACCOUNT = "0x5555555555555555555555555555555555555555";

  let mockProvider: ethers.Provider;
  let client: DelegationClient;

  beforeEach(() => {
    // Minimal provider mock — we test the client logic, not ethers internals
    mockProvider = {
      getNetwork: vi.fn().mockResolvedValue({ chainId: 1n }),
    } as unknown as ethers.Provider;

    client = new DelegationClient(config, mockProvider);

    // Stub the internal contract methods
    const proto = Object.getPrototypeOf(client);
    (client as unknown as { token: { delegates: ReturnType<typeof vi.fn>; getVotes: ReturnType<typeof vi.fn>; getPastVotes: ReturnType<typeof vi.fn> } }).token = {
      delegates: vi.fn().mockResolvedValue(DELEGATEE),
      getVotes: vi.fn().mockResolvedValue(ethers.parseEther("1000")),
      getPastVotes: vi.fn().mockResolvedValue(ethers.parseEther("900")),
      interface: { parseLog: vi.fn() },
      queryFilter: vi.fn().mockResolvedValue([]),
      filters: { DelegateChanged: vi.fn().mockReturnValue({}) },
      delegate: vi.fn().mockResolvedValue({ wait: vi.fn().mockResolvedValue({ hash: "0xabc" }) }),
    } as never;
  });

  it("returns current delegate", async () => {
    const delegate = await client.getCurrentDelegate(ACCOUNT);
    expect(delegate).toBe(DELEGATEE);
  });

  it("returns current voting power", async () => {
    const power = await client.getVotingPower(ACCOUNT);
    expect(power).toBe(ethers.parseEther("1000"));
  });

  it("returns historical voting power at block", async () => {
    const power = await client.getHistoricalVotingPower(ACCOUNT, 18_000_000n);
    expect(power).toBe(ethers.parseEther("900"));
  });

  it("returns empty delegation history when no events", async () => {
    const history = await client.getDelegationHistory(ACCOUNT, 0);
    expect(history).toHaveLength(0);
  });
});
