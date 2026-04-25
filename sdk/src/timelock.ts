import { ethers } from "ethers";
import type { GovernanceConfig, TimelockOperation } from "./types.js";

const TIMELOCK_ABI = [
  "function getMinDelay() view returns (uint256)",
  "function getTimestamp(bytes32 id) view returns (uint256)",
  "function isOperation(bytes32 id) view returns (bool)",
  "function isOperationPending(bytes32 id) view returns (bool)",
  "function isOperationReady(bytes32 id) view returns (bool)",
  "function isOperationDone(bytes32 id) view returns (bool)",
  "function hashOperationBatch(address[] targets, uint256[] values, bytes[] payloads, bytes32 predecessor, bytes32 salt) pure returns (bytes32)",
  "event CallScheduled(bytes32 indexed id, uint256 indexed index, address target, uint256 value, bytes data, bytes32 predecessor, uint256 delay)",
  "event CallExecuted(bytes32 indexed id, uint256 indexed index, address target, uint256 value, bytes data)",
  "event Cancelled(bytes32 indexed id)",
];

export class TimelockClient {
  private timelock: ethers.Contract;

  constructor(config: GovernanceConfig, provider: ethers.Provider) {
    this.timelock = new ethers.Contract(config.timelockAddress, TIMELOCK_ABI, provider);
  }

  async getMinDelay(): Promise<bigint> {
    return this.timelock.getMinDelay();
  }

  async getOperationStatus(id: string): Promise<TimelockOperation["status"]> {
    if (await this.timelock.isOperationDone(id)) return "done";
    if (await this.timelock.isOperationReady(id)) return "ready";
    if (await this.timelock.isOperationPending(id)) return "pending";
    return "cancelled";
  }

  async getOperationTimestamp(id: string): Promise<bigint> {
    return this.timelock.getTimestamp(id);
  }

  async computeOperationId(
    targets: string[],
    values: bigint[],
    payloads: string[],
    predecessor: string,
    salt: string
  ): Promise<string> {
    return this.timelock.hashOperationBatch(targets, values, payloads, predecessor, salt);
  }

  // Returns seconds until executable, 0 if ready now, -1 if not in queue.
  async timeUntilExecutable(id: string): Promise<number> {
    const isPending = await this.timelock.isOperationPending(id);
    if (!isPending) return -1;
    const ts = await this.getOperationTimestamp(id);
    const now = BigInt(Math.floor(Date.now() / 1000));
    if (ts <= now) return 0;
    return Number(ts - now);
  }

  async getPendingOperations(fromBlock: number): Promise<Array<{ id: string; eta: bigint }>> {
    const [scheduled, executed, cancelled] = await Promise.all([
      this.timelock.queryFilter(this.timelock.filters.CallScheduled(), fromBlock),
      this.timelock.queryFilter(this.timelock.filters.CallExecuted(), fromBlock),
      this.timelock.queryFilter(this.timelock.filters.Cancelled(), fromBlock),
    ]);

    const doneIds = new Set<string>();
    for (const e of [...executed, ...cancelled]) {
      const parsed = this.timelock.interface.parseLog(e);
      if (parsed) doneIds.add(parsed.args.id as string);
    }

    const pending: Array<{ id: string; eta: bigint }> = [];
    const seen = new Set<string>();
    for (const e of scheduled) {
      const parsed = this.timelock.interface.parseLog(e);
      if (!parsed) continue;
      const id = parsed.args.id as string;
      if (seen.has(id) || doneIds.has(id)) continue;
      seen.add(id);
      const ts = await this.getOperationTimestamp(id);
      if (ts > 1n) pending.push({ id, eta: ts });
    }
    return pending;
  }
}
