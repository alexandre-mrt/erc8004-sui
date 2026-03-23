/// Reputation Registry for ERC-8004 Trustless Agents on Sui.
///
/// Stores feedback from clients about agents. Feedback includes a numeric value
/// with configurable decimals, optional tags for categorization, and optional
/// off-chain URIs for detailed reports. Only non-owners can submit feedback
/// (prevents self-rating).
module erc8004_sui::reputation_registry;

use std::string::String;
use sui::event;
use sui::table::{Self, Table};
use erc8004_sui::types;
use erc8004_sui::identity_registry::IdentityRegistry;

// === Error Codes ===

const ESelfFeedback: u64 = 3;
const EInvalidDecimals: u64 = 4;
const EFeedbackNotFound: u64 = 5;
const EAlreadyRevoked: u64 = 6;
const ENotOwner: u64 = 1;

// === Structs ===

/// Composite key for looking up feedback by (agent_id, client).
public struct ClientKey has copy, drop, store {
    agent_id: u64,
    client: address,
}

/// A single feedback entry stored on-chain.
public struct FeedbackEntry has copy, drop, store {
    client: address,
    feedback_index: u64,
    /// Absolute value of the feedback score
    value: u64,
    /// Whether the value is negative
    is_negative: bool,
    /// Number of decimal places (0-18)
    value_decimals: u8,
    /// Primary categorization tag
    tag1: String,
    /// Secondary categorization tag
    tag2: String,
    /// Whether this feedback has been revoked
    is_revoked: bool,
}

/// Shared singleton for the reputation system.
public struct ReputationRegistry has key {
    id: UID,
    /// agent_id -> list of feedback entries
    feedbacks: Table<u64, vector<FeedbackEntry>>,
    /// (agent_id, client) -> last feedback index for that client
    client_indexes: Table<ClientKey, u64>,
    /// agent_id -> list of unique client addresses
    agent_clients: Table<u64, vector<address>>,
}

// === Events ===

public struct NewFeedback has copy, drop {
    agent_id: u64,
    client_address: address,
    feedback_index: u64,
    value: u64,
    is_negative: bool,
    value_decimals: u8,
    tag1: String,
    tag2: String,
    endpoint: String,
    feedback_uri: String,
    feedback_hash: vector<u8>,
}

public struct FeedbackRevoked has copy, drop {
    agent_id: u64,
    client_address: address,
    feedback_index: u64,
}

public struct ResponseAppended has copy, drop {
    agent_id: u64,
    client_address: address,
    feedback_index: u64,
    responder: address,
    response_uri: String,
    response_hash: vector<u8>,
}

// === Init ===

fun init(ctx: &mut TxContext) {
    transfer::share_object(ReputationRegistry {
        id: object::new(ctx),
        feedbacks: table::new(ctx),
        client_indexes: table::new(ctx),
        agent_clients: table::new(ctx),
    });
}

// === Public Functions ===

/// Submit feedback for an agent.
/// The caller must not be the agent owner (prevents self-rating).
/// `endpoint`, `feedback_uri`, and `feedback_hash` are emitted in the event but not stored.
public fun give_feedback(
    registry: &mut ReputationRegistry,
    identity_registry: &IdentityRegistry,
    agent_id: u64,
    value: u64,
    is_negative: bool,
    value_decimals: u8,
    tag1: String,
    tag2: String,
    endpoint: String,
    feedback_uri: String,
    feedback_hash: vector<u8>,
    ctx: &mut TxContext,
) {
    let sender = ctx.sender();

    // Validate agent exists and caller is not the owner
    let owner = identity_registry.get_agent_owner(agent_id);
    assert!(sender != owner, ESelfFeedback);
    assert!(value_decimals <= types::max_value_decimals(), EInvalidDecimals);

    // Compute feedback index for this client
    let client_key = ClientKey { agent_id, client: sender };
    let feedback_index = if (registry.client_indexes.contains(client_key)) {
        let current = *registry.client_indexes.borrow(client_key);
        *registry.client_indexes.borrow_mut(client_key) = current + 1;
        current + 1
    } else {
        registry.client_indexes.add(client_key, 1);
        // Track new client
        if (!registry.agent_clients.contains(agent_id)) {
            registry.agent_clients.add(agent_id, vector[]);
        };
        registry.agent_clients.borrow_mut(agent_id).push_back(sender);
        1
    };

    let entry = FeedbackEntry {
        client: sender,
        feedback_index,
        value,
        is_negative,
        value_decimals,
        tag1,
        tag2,
        is_revoked: false,
    };

    // Store feedback
    if (!registry.feedbacks.contains(agent_id)) {
        registry.feedbacks.add(agent_id, vector[]);
    };
    registry.feedbacks.borrow_mut(agent_id).push_back(entry);

    event::emit(NewFeedback {
        agent_id,
        client_address: sender,
        feedback_index,
        value,
        is_negative,
        value_decimals,
        tag1,
        tag2,
        endpoint,
        feedback_uri,
        feedback_hash,
    });
}

/// Revoke feedback. Only the original submitter can revoke.
public fun revoke_feedback(
    registry: &mut ReputationRegistry,
    agent_id: u64,
    feedback_index: u64,
    ctx: &mut TxContext,
) {
    let sender = ctx.sender();
    assert!(registry.feedbacks.contains(agent_id), EFeedbackNotFound);

    let feedbacks = registry.feedbacks.borrow_mut(agent_id);
    let mut found = false;
    let mut i = 0;
    let len = feedbacks.length();

    while (i < len) {
        let entry = &mut feedbacks[i];
        if (entry.client == sender && entry.feedback_index == feedback_index) {
            assert!(!entry.is_revoked, EAlreadyRevoked);
            entry.is_revoked = true;
            found = true;
            break
        };
        i = i + 1;
    };

    assert!(found, EFeedbackNotFound);

    event::emit(FeedbackRevoked {
        agent_id,
        client_address: sender,
        feedback_index,
    });
}

/// Agent owner appends a response to a feedback entry.
/// This is emitted as an event only (responses are not stored on-chain).
public fun append_response(
    identity_registry: &IdentityRegistry,
    agent_id: u64,
    client_address: address,
    feedback_index: u64,
    response_uri: String,
    response_hash: vector<u8>,
    ctx: &mut TxContext,
) {
    let sender = ctx.sender();
    let owner = identity_registry.get_agent_owner(agent_id);
    assert!(sender == owner, ENotOwner);

    event::emit(ResponseAppended {
        agent_id,
        client_address,
        feedback_index,
        responder: sender,
        response_uri,
        response_hash,
    });
}

// === Public Read Functions ===

/// Get aggregated summary for an agent, optionally filtered by client addresses and tags.
/// Returns (count, sum_value, sum_is_negative, value_decimals).
/// Empty `client_addresses` means all clients. Empty tags mean no tag filtering.
public fun get_summary(
    registry: &ReputationRegistry,
    agent_id: u64,
    client_addresses: vector<address>,
    tag1: String,
    tag2: String,
): (u64, u64, bool, u8) {
    if (!registry.feedbacks.contains(agent_id)) {
        return (0, 0, false, 0)
    };

    let feedbacks = registry.feedbacks.borrow(agent_id);
    let filter_clients = !client_addresses.is_empty();
    let filter_tag1 = !tag1.is_empty();
    let filter_tag2 = !tag2.is_empty();

    let mut count: u64 = 0;
    let mut positive_sum: u64 = 0;
    let mut negative_sum: u64 = 0;
    let mut max_decimals: u8 = 0;

    let mut i = 0;
    let len = feedbacks.length();

    while (i < len) {
        let entry = &feedbacks[i];
        i = i + 1;

        if (entry.is_revoked) continue;

        // Client filter
        if (filter_clients && !client_addresses.contains(&entry.client)) continue;

        // Tag filters
        if (filter_tag1 && entry.tag1 != tag1) continue;
        if (filter_tag2 && entry.tag2 != tag2) continue;

        count = count + 1;
        if (entry.is_negative) {
            negative_sum = negative_sum + entry.value;
        } else {
            positive_sum = positive_sum + entry.value;
        };
        if (entry.value_decimals > max_decimals) {
            max_decimals = entry.value_decimals;
        };
    };

    // Compute net result
    if (positive_sum >= negative_sum) {
        (count, positive_sum - negative_sum, false, max_decimals)
    } else {
        (count, negative_sum - positive_sum, true, max_decimals)
    }
}

/// Read a single feedback entry.
public fun read_feedback(
    registry: &ReputationRegistry,
    agent_id: u64,
    client: address,
    feedback_index: u64,
): FeedbackEntry {
    assert!(registry.feedbacks.contains(agent_id), EFeedbackNotFound);

    let feedbacks = registry.feedbacks.borrow(agent_id);
    let mut i = 0;
    let len = feedbacks.length();

    while (i < len) {
        let entry = &feedbacks[i];
        if (entry.client == client && entry.feedback_index == feedback_index) {
            return *entry
        };
        i = i + 1;
    };

    abort EFeedbackNotFound
}

/// Get all unique client addresses that have given feedback to an agent.
public fun get_clients(
    registry: &ReputationRegistry,
    agent_id: u64,
): vector<address> {
    if (!registry.agent_clients.contains(agent_id)) {
        return vector[]
    };
    *registry.agent_clients.borrow(agent_id)
}

/// Get the last feedback index for a specific client on an agent.
public fun get_last_index(
    registry: &ReputationRegistry,
    agent_id: u64,
    client: address,
): u64 {
    let key = ClientKey { agent_id, client };
    if (!registry.client_indexes.contains(key)) {
        return 0
    };
    *registry.client_indexes.borrow(key)
}

// === FeedbackEntry Accessors ===

public fun feedback_client(entry: &FeedbackEntry): address { entry.client }
public fun feedback_index(entry: &FeedbackEntry): u64 { entry.feedback_index }
public fun feedback_value(entry: &FeedbackEntry): u64 { entry.value }
public fun feedback_is_negative(entry: &FeedbackEntry): bool { entry.is_negative }
public fun feedback_value_decimals(entry: &FeedbackEntry): u8 { entry.value_decimals }
public fun feedback_tag1(entry: &FeedbackEntry): String { entry.tag1 }
public fun feedback_tag2(entry: &FeedbackEntry): String { entry.tag2 }
public fun feedback_is_revoked(entry: &FeedbackEntry): bool { entry.is_revoked }

// === Test Helpers ===

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}
