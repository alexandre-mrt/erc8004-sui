# ERC-8004 on Sui

A Move port of [ERC-8004 "Trustless Agents"](https://eips.ethereum.org/EIPS/eip-8004) — the three registries (Identity, Reputation, Validation) that give autonomous agents an on-chain identity, a feedback record, and third-party attestations.

The interesting part of this project is not the feature list, it is what has to change when the registries stop being an ERC-721 contract plus a few `mapping`s and become Sui objects. That is what most of this README is about.

Status: **testnet deployment, 33 passing Move unit tests, not audited, no off-chain indexer or SDK.** See [Limitations](#limitations) before assuming anything works at scale.

## Deployment (Sui testnet)

| | |
|---|---|
| Package ID | [`0x49c6bd49ba479ba651210663d52bf5fa0ed8f67e89a8f813edbdf10e2ad4b463`](https://suiscan.xyz/testnet/object/0x49c6bd49ba479ba651210663d52bf5fa0ed8f67e89a8f813edbdf10e2ad4b463) |
| `IdentityRegistry` (shared) | `0x522136dfde8f0286de2dec0d8203abb3ad80a185ca6158aad540326c2c0f7074` |
| `ReputationRegistry` (shared) | `0x00d49fdfc77af3903f0ffa8a3ac5e1a6c8163207d80c9145949201823e1d9389` |
| `ValidationRegistry` (shared) | `0x19d62216ea38f0c70bcf08ab0aa0f10975f580ff4b6fd0b9ac4b03108dd557c3` |
| Example registration tx | [`2aec9FQx6XakGuoW8RX9UGJUWmrYTSTpj5ZzsTSeYFYQ`](https://suiscan.xyz/testnet/tx/2aec9FQx6XakGuoW8RX9UGJUWmrYTSTpj5ZzsTSeYFYQ) |

Register an agent against the live package:

```bash
sui client call \
  --package 0x49c6bd49ba479ba651210663d52bf5fa0ed8f67e89a8f813edbdf10e2ad4b463 \
  --module identity_registry --function register_simple \
  --args 0x522136dfde8f0286de2dec0d8203abb3ad80a185ca6158aad540326c2c0f7074 \
         "https://example.com/agent.json" \
  --gas-budget 50000000
```

## What changes when the registries become Sui objects

### 1. Ownership replaces the ownership check

On Ethereum the Identity Registry is an ERC-721 collection: `agentId` is a token id and every mutating function starts with the same guard, `require(msg.sender == ownerOf(agentId))`.

On Sui the identity is an owned object, so that guard disappears from the code entirely:

```move
public fun set_agent_uri(agent: &mut AgentIdentity, new_uri: String, ctx: &mut TxContext) {
    agent.agent_uri = new_uri;      // no ownership assert anywhere
    ...
}
```

A transaction can only obtain `&mut AgentIdentity` if its sender owns that object — the validator rejects the transaction otherwise, before any Move code runs. Authorization moves from contract logic into the type system and the transaction validity rules. It is also cheaper: no storage read to answer "who owns this?".

### 2. …but the *other two* registries still need an owner lookup

The identity module gets away with pure object ownership. The reputation and validation modules do not:

* `give_feedback` must reject the agent owner rating their own agent (`ESelfFeedback`). The caller is a *client*, not the owner, so they cannot pass the owner's `AgentIdentity` — an owned object is only accessible to its owner inside a transaction.
* `validation_request` and `append_response` must accept **only** the owner, again from a call where the object may not be an input.

So `IdentityRegistry` (a shared object) keeps `Table<u64, address> agent_owners` — an owner index that duplicates state the object model already tracks. That is the central trade-off of this port: reputation and validation are *third-party* views of an agent, and third parties cannot see owned objects, so a shared mirror is unavoidable.

### 3. The duplicated state is exactly where a bug lives — so the object is made non-`store`

A mirror of ownership can desync. If `AgentIdentity` had the `store` ability, anyone could `transfer::public_transfer` it to a new owner and the `agent_owners` table would keep pointing at the *old* address: the old owner would still be able to request validations and post responses, the new one could not, and self-feedback protection would guard the wrong account.

The fix is to make that transfer impossible outside the package:

```move
public struct AgentIdentity has key { ... }   // key, deliberately NOT store

public fun transfer_agent(
    registry: &mut IdentityRegistry,
    agent: AgentIdentity,      // by value: only the current owner can supply it
    new_owner: address,
    ctx: &mut TxContext,
) {
    *registry.agent_owners.borrow_mut(agent.agent_id) = new_owner;
    transfer::transfer(agent, new_owner);   // private transfer, same tx
}
```

Object and index move together, atomically. The price is composability: without `store`, an `AgentIdentity` cannot be wrapped in another object, put in a Kiosk, or traded by a generic marketplace. An ERC-721 agent on Ethereum *is* tradeable on OpenSea. This port trades that away for an index that cannot lie.

### 4. The sequential agent id is a contention point

ERC-8004 numbers agents `1, 2, 3, …`, and the port keeps that (`next_agent_id` on the shared registry) for spec compatibility. On Sui, a monotonic counter on a shared object means **every registration must be sequenced through consensus against the same object** — registrations cannot execute in parallel.

The Sui-native alternative is to drop numeric ids and key everything by the agent object's `ID` (`UID`-derived, globally unique, allocated with no shared state). Registration would then be a fast-path transaction touching nothing shared. That was not done here because it breaks id-compatibility with the ERC-8004 interface, which was the point of the port. It is the first thing to change if this were to run for real.

### 5. Other mappings

| ERC-8004 (Solidity) | This port (Move) |
|---|---|
| ERC-721 token, `ownerOf` | Owned `AgentIdentity` object; ownership *is* the auth |
| `mapping(uint256 => …)` in contract storage | `Table<…>` on a shared registry object (one dynamic field per entry) |
| Per-agent metadata `mapping` | `VecMap<String, vector<u8>>` inlined in the agent object (bounded, read for free with the object) |
| `int128` feedback score | `u64 value` + `bool is_negative` — Move has no signed integers |
| `msg.sender` | `ctx.sender()` |
| `emit` + subgraph | `sui::event::emit` + event query / custom indexer |
| Deploy-time singleton | `init()` creating one shared object per registry at publish |
| `block.timestamp` | `sui::clock::Clock` passed in as an argument |

Like the EVM version, bulky payloads (`feedback_uri`, `response_uri`, hashes, endpoints) are carried in **events only**, never stored — the on-chain state holds the score and the pointer discipline, the content lives off-chain.

## Modules

```
sources/
  types.move                 shared error codes and constants
  identity_registry.move     AgentIdentity (owned) + IdentityRegistry (shared, owner index)
  reputation_registry.move   client feedback: value/decimals/tags, revoke, owner response, filtered summary
  validation_registry.move   owner requests a validator, validator answers 0-100, progressive updates
```

## Build, test, deploy

```bash
sui move build
sui move test          # 33 tests, all passing (sui 1.72.1)
sui client publish --gas-budget 200000000
```

Test breakdown, as reported by `sui move test`: 11 identity, 13 reputation, 9 validation. They cover registration and the agent id counter, metadata writes and the reserved `agentWallet` key, wallet set/unset, ownership transfer keeping the owner index in sync, self-feedback rejection, feedback revocation, tag- and client-filtered summaries, negative-score aggregation, decimals bounds, validator-only responses, owner-only requests, progressive validation states, and the 0-100 response bound.

CI runs `sui move build` + `sui move test` on every push and PR (`.github/workflows/ci.yml`).

## Limitations

Honest list of what this is not:

* **Unbounded gas in the reputation registry.** All feedback for an agent lives in a single `vector<FeedbackEntry>` inside one `Table` entry. `get_summary`, `read_feedback` and `revoke_feedback` scan it linearly, and the whole vector is loaded on every write. An agent with a large feedback history will eventually become too expensive to write to. The right design is one dynamic field per feedback entry plus off-chain aggregation from events; this port does not do that.
* **No Sybil resistance.** `give_feedback` is permissionless — any address can submit unlimited feedback for any agent, at gas cost only. ERC-8004 has the same property and pushes the problem to off-chain client-set filtering (`get_summary` accepts a client allow-list, which is the intended mitigation), but there is no staking, no attestation of the client, no rate limit.
* **Re-requesting a validation overwrites it.** `validation_request` called twice with the same `request_hash` resets the entry, discarding any response already recorded.
* **Truncated mean.** `validation_registry::get_summary` averages `u8` responses with integer division.
* **No indexer, no SDK, no payments.** Events are emitted but nothing consumes them. x402-style payment flows and validator staking/slashing economics are out of scope.
* **Not audited, testnet only.** The `UpgradeCap` is held by the publishing address; there is no upgrade policy.

## References

* [EIP-8004: Trustless Agents](https://eips.ethereum.org/EIPS/eip-8004)
* [Solidity reference implementation](https://github.com/ChaosChain/trustless-agents-erc-ri)

MIT licensed.
