# onchain-governance-framework

![CI](https://github.com/ameerozigi/onchain-governance-framework/actions/workflows/ci.yml/badge.svg)
![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)
![Solidity](https://img.shields.io/badge/Solidity-0.8.24-363636)

A governance primitive any protocol can drop in. Proposal creation, weighted voting (ERC-20 + ERC-721 + delegation), timelock execution, and veto guardian — designed to be audited and understood, not copy-pasted.

---

## Architecture

```
                    ┌─────────────────────────────────────┐
                    │         GovernorTimelockControl       │
                    │                                       │
                    │  propose() → vote → queue → execute  │
                    │                                       │
                    │  GovernorVotes (weight calculation)   │
                    │    ERC-20Votes checkpoint balance     │
                    │    + NFT count × multiplier           │
                    │    linear or quadratic — deploy flag  │
                    └──────────────┬──────────────────────┘
                                   │ schedules/executes
                    ┌──────────────▼──────────────────────┐
                    │              Timelock                 │
                    │   2-day default delay                 │
                    │   proposer = governor                 │
                    │   executor = governor                 │
                    └──────────────┬──────────────────────┘
                                   │ can cancel within 48h
                    ┌──────────────▼──────────────────────┐
                    │           VetoGuardian                │
                    │   48h veto window post-queue          │
                    │   renounceGuardian() → permanent      │
                    └────────────────────────────────────  ┘
```

---

## Proposal Lifecycle

```
Pending (voting delay, default ~24h)
  ↓
Active (voting period, default 7 days)
  ↓
Succeeded / Defeated
  ↓  (Succeeded only)
Queued (timelock delay, 2 days)
  ↓  (VetoGuardian 48h window)
Executed
```

Any queued proposal can be vetoed by the guardian within 48 hours of queuing. After that window, the guardian cannot interfere.

---

## Voting Mechanics

**Linear (default):** weight = checkpoint balance + (nft_count × NFT_MULTIPLIER)

**Quadratic (optional):** weight = sqrt(token_balance) + (nft_count × NFT_MULTIPLIER) — reduces whale dominance without full 1p1v.

**Off-chain votes (gasless):** Voters sign EIP-712 ballot structs offline. A relayer submits `castVoteBySig()` on their behalf. The relayer pays gas, the voter pays nothing. Signature binds to a specific proposalId and support value — cannot be replayed.

**Snapshot:** Voting weight is snapshotted at the block when voting begins (`voteStart`). Any tokens bought or delegated after that block have no effect on this proposal. This is what makes the system resistant to flash loan governance attacks.

---

## Governance Attack Taxonomy

| Attack | Mechanism | Defence in this framework |
|--------|-----------|--------------------------|
| Flash loan governance | Borrow tokens, vote, repay in one tx | Snapshot at `voteStart` — tokens must be held before voting opens |
| Vote buying | Pay voters off-chain to vote a certain way | Off-chain problem; on-chain: castVoteBySig has no payable component, reason is public |
| Quorum manipulation | Abstain bomb or low-turnout ambush | Dynamic quorum: scales with participation. 30%+ turnout doubles the quorum threshold |
| Rogue proposer | Malicious proposal sneaks through | 1% supply threshold to propose + 7-day voting window + 2-day timelock + veto window |
| Governance takeover | Accumulate majority, pass parameter change | Timelock delay + veto guardian + quadratic mode reduces whale advantage |
| Emergency bypass | Use emergency module to skip delay | Emergency requires 2-of-3 council + 5% quorum + 24h voting. Cannot skip timelock entirely |

---

## Deployment

```bash
cp .env.example .env
# Fill in GOVERNANCE_TOKEN, GUARDIAN, PRIVATE_KEY, RPC_URL

forge script contracts/script/Deploy.s.sol --rpc-url $RPC_URL --broadcast --verify
```

The deploy script:
1. Deploys `Timelock` with 2-day delay
2. Deploys `GovernorTimelockControl`
3. Grants governor proposer/executor/canceller roles on the timelock
4. Deploys `VetoGuardian` with guardian address
5. **Revokes deployer's admin role** — governance is autonomous from block one

---

## SDK Quick Start

```typescript
import { ProposalBuilder, GovernorClient, VotingClient } from "@ameerozigi/governance-sdk";
import { ethers } from "ethers";

const provider = new ethers.JsonRpcProvider(process.env.RPC_URL);
const signer = new ethers.Wallet(process.env.PRIVATE_KEY!, provider);
const config = { governorAddress: "0x...", timelockAddress: "0x...", tokenAddress: "0x...", rpcUrl: "" };

// Build a proposal
const proposal = new ProposalBuilder("GIP-5: Reduce protocol fee to 30bps")
  .call("0xProtocol", "setFee(uint256)", [30])
  .build();

// Submit
const client = new GovernorClient(config, signer);
const proposalId = await client.propose(...Object.values(proposal));

// Vote off-chain, submit via relayer
const voting = new VotingClient(config, signer);
const signed = await voting.signVote(proposalId, "for", signer);
// Hand `signed` to your relayer — they call submitSignedVote()
```

---

## Running Tests

```bash
# Unit tests
forge test -vvv

# Invariant tests (more runs in CI profile)
forge test --match-path "contracts/test/*Invariants*" -vvv

# SDK
cd sdk && npm ci && npm test
```

---

## Design Decisions

**Why not fork OpenZeppelin Governor?** OZ Governor is battle-tested but monolithic — inheriting it means inheriting its assumptions. Building from scratch lets you see exactly which invariants matter: vote snapshot isolation, quorum calculation, timelock integration. When you audit governance code, you need to understand every line, not just the diffs from an upstream.

**Why quadratic voting as an option?** Pure 1-token-1-vote creates governance plutocracy over time. Quadratic voting sqrt(balance) reduces the marginal value of additional tokens for large holders without eliminating their influence entirely. It's a tool, not a dogma — hence the deploy-time flag.

**Why a 48-hour veto window instead of a multisig veto?** A multisig veto can block governance indefinitely (if the multisig is unresponsive or captured). A time-bounded window gives the guardian meaningful emergency power while ensuring that if they don't act within 48 hours, the community's decision stands. `renounceGuardian()` removes this permanently when the protocol is mature enough.

---

## License

MIT
