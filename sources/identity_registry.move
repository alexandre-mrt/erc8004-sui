/// Identity Registry for ERC-8004 Trustless Agents on Sui.
///
/// Each agent gets a unique AgentIdentity (owned object) upon registration.
/// The IdentityRegistry is a shared singleton that maintains the global agent counter
/// and an owner lookup table.
module erc8004_sui::identity_registry;

use std::string::String;
use sui::event;
use sui::table::{Self, Table};
use sui::vec_map::{Self, VecMap};
use erc8004_sui::types;

// === Error Codes ===

const EReservedKey: u64 = 10;
const EMetadataMismatch: u64 = 11;
const EInvalidAgentId: u64 = 2;

// === Structs ===

/// Shared singleton registry that tracks all registered agents.
public struct IdentityRegistry has key {
    id: UID,
    /// Monotonically increasing counter for agent IDs (starts at 1)
    next_agent_id: u64,
    /// Maps agent_id -> owner address for ownership verification
    agent_owners: Table<u64, address>,
}

/// Owned object representing an agent's on-chain identity.
/// Transferred to the registering address upon creation.
///
/// Deliberately has `key` but NOT `store`: the object can only be moved by
/// `transfer_agent` below, which keeps `IdentityRegistry.agent_owners` in sync.
/// With `store`, anyone could `public_transfer` the object and the registry's
/// owner table — which the reputation and validation registries rely on for
/// authorization — would silently go stale.
public struct AgentIdentity has key {
    id: UID,
    /// Unique numeric identifier assigned by the registry
    agent_id: u64,
    /// URI pointing to the off-chain agent registration file (JSON)
    agent_uri: String,
    /// On-chain key-value metadata store
    metadata: VecMap<String, vector<u8>>,
    /// Optional payment destination address
    agent_wallet: Option<address>,
}

// === Events ===

public struct AgentRegistered has copy, drop {
    agent_id: u64,
    agent_uri: String,
    owner: address,
}

public struct AgentURIUpdated has copy, drop {
    agent_id: u64,
    new_uri: String,
    updated_by: address,
}

public struct MetadataUpdated has copy, drop {
    agent_id: u64,
    metadata_key: String,
    metadata_value: vector<u8>,
}

public struct AgentWalletSet has copy, drop {
    agent_id: u64,
    wallet: address,
}

public struct AgentWalletUnset has copy, drop {
    agent_id: u64,
}

public struct AgentTransferred has copy, drop {
    agent_id: u64,
    from: address,
    to: address,
}

// === Init ===

/// Creates the shared IdentityRegistry singleton on package publish.
fun init(ctx: &mut TxContext) {
    transfer::share_object(IdentityRegistry {
        id: object::new(ctx),
        next_agent_id: 1,
        agent_owners: table::new(ctx),
    });
}

// === Public Entry Functions ===

/// Register a new agent with URI and optional metadata.
/// The AgentIdentity object is transferred to the caller.
#[allow(lint(self_transfer))]
public fun register(
    registry: &mut IdentityRegistry,
    agent_uri: String,
    metadata_keys: vector<String>,
    metadata_values: vector<vector<u8>>,
    ctx: &mut TxContext,
) {
    let keys_len = metadata_keys.length();
    assert!(keys_len == metadata_values.length(), EMetadataMismatch);

    let sender = ctx.sender();
    let agent_id = registry.next_agent_id;
    registry.next_agent_id = agent_id + 1;

    // Build metadata VecMap
    let mut metadata = vec_map::empty();
    let mut i = 0;
    while (i < keys_len) {
        let key = metadata_keys[i];
        let key_bytes = key.into_bytes();
        assert!(key_bytes != types::reserved_wallet_key(), EReservedKey);
        metadata.insert(key, metadata_values[i]);
        i = i + 1;
    };

    // Track owner in registry
    registry.agent_owners.add(agent_id, sender);

    let agent = AgentIdentity {
        id: object::new(ctx),
        agent_id,
        agent_uri,
        metadata,
        agent_wallet: option::none(),
    };

    event::emit(AgentRegistered {
        agent_id,
        agent_uri: agent.agent_uri,
        owner: sender,
    });

    transfer::transfer(agent, sender);
}

/// Register a new agent with URI only (no metadata).
public fun register_simple(
    registry: &mut IdentityRegistry,
    agent_uri: String,
    ctx: &mut TxContext,
) {
    register(registry, agent_uri, vector[], vector[], ctx);
}

/// Update the agent URI. Only the agent owner can call this.
public fun set_agent_uri(
    agent: &mut AgentIdentity,
    new_uri: String,
    ctx: &mut TxContext,
) {
    agent.agent_uri = new_uri;

    event::emit(AgentURIUpdated {
        agent_id: agent.agent_id,
        new_uri,
        updated_by: ctx.sender(),
    });
}

/// Set a metadata key-value pair. The key "agentWallet" is reserved.
public fun set_metadata(
    agent: &mut AgentIdentity,
    key: String,
    value: vector<u8>,
    _ctx: &mut TxContext,
) {
    let key_bytes = key.into_bytes();
    assert!(key_bytes != types::reserved_wallet_key(), EReservedKey);

    if (agent.metadata.contains(&key)) {
        *agent.metadata.get_mut(&key) = value;
    } else {
        agent.metadata.insert(key, value);
    };

    event::emit(MetadataUpdated {
        agent_id: agent.agent_id,
        metadata_key: key,
        metadata_value: value,
    });
}

/// Set the agent wallet (payment destination address).
public fun set_agent_wallet(
    agent: &mut AgentIdentity,
    new_wallet: address,
    _ctx: &mut TxContext,
) {
    agent.agent_wallet = option::some(new_wallet);

    event::emit(AgentWalletSet {
        agent_id: agent.agent_id,
        wallet: new_wallet,
    });
}

/// Remove the agent wallet.
public fun unset_agent_wallet(
    agent: &mut AgentIdentity,
    _ctx: &mut TxContext,
) {
    agent.agent_wallet = option::none();

    event::emit(AgentWalletUnset {
        agent_id: agent.agent_id,
    });
}

/// Transfer an agent identity to a new owner and update the registry's owner
/// table in the same transaction. This is the ONLY way to move an AgentIdentity
/// (the struct has no `store` ability), so `agent_owners` can never go stale.
public fun transfer_agent(
    registry: &mut IdentityRegistry,
    agent: AgentIdentity,
    new_owner: address,
    ctx: &mut TxContext,
) {
    let agent_id = agent.agent_id;
    let sender = ctx.sender();

    assert!(registry.agent_owners.contains(agent_id), EInvalidAgentId);
    *registry.agent_owners.borrow_mut(agent_id) = new_owner;

    event::emit(AgentTransferred {
        agent_id,
        from: sender,
        to: new_owner,
    });

    transfer::transfer(agent, new_owner);
}

// === Public Read Functions ===

/// Get the agent ID from an AgentIdentity object.
public fun agent_id(agent: &AgentIdentity): u64 {
    agent.agent_id
}

/// Get the agent URI.
public fun agent_uri(agent: &AgentIdentity): String {
    agent.agent_uri
}

/// Get the agent wallet address.
public fun agent_wallet(agent: &AgentIdentity): Option<address> {
    agent.agent_wallet
}

/// Get a metadata value by key.
public fun get_metadata(agent: &AgentIdentity, key: &String): &vector<u8> {
    agent.metadata.get(key)
}

/// Check if a metadata key exists.
public fun has_metadata(agent: &AgentIdentity, key: &String): bool {
    agent.metadata.contains(key)
}

/// Get the owner address for an agent ID from the registry.
public fun get_agent_owner(registry: &IdentityRegistry, agent_id: u64): address {
    assert!(registry.agent_owners.contains(agent_id), EInvalidAgentId);
    *registry.agent_owners.borrow(agent_id)
}

/// Check if an agent ID exists in the registry.
public fun agent_exists(registry: &IdentityRegistry, agent_id: u64): bool {
    registry.agent_owners.contains(agent_id)
}

/// Get the next agent ID that will be assigned.
public fun next_agent_id(registry: &IdentityRegistry): u64 {
    registry.next_agent_id
}

// === Test Helpers ===

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}
