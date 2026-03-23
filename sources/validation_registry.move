/// Validation Registry for ERC-8004 Trustless Agents on Sui.
///
/// Enables agents to request validation from designated validators.
/// Validators submit responses with a score (0-100) and optional evidence.
/// Supports progressive validation states (multiple responses per request).
module erc8004_sui::validation_registry;

use std::string::String;
use sui::event;
use sui::table::{Self, Table};
use sui::clock::Clock;
use erc8004_sui::types;
use erc8004_sui::identity_registry::IdentityRegistry;

// === Error Codes ===

const ENotOwner: u64 = 1;
const EInvalidResponse: u64 = 7;
const ERequestNotFound: u64 = 8;
const ENotValidator: u64 = 9;

// === Structs ===

/// A validation entry tracking the state of a validation request.
public struct ValidationEntry has copy, drop, store {
    validator_address: address,
    agent_id: u64,
    /// 0-100 score (0=failed, 100=passed)
    response: u8,
    response_hash: vector<u8>,
    tag: String,
    /// Epoch timestamp of last update
    last_update: u64,
    /// Whether a response has been submitted
    has_response: bool,
}

/// Shared singleton for the validation system.
public struct ValidationRegistry has key {
    id: UID,
    /// request_hash -> ValidationEntry
    validations: Table<vector<u8>, ValidationEntry>,
    /// agent_id -> list of request hashes
    agent_validations: Table<u64, vector<vector<u8>>>,
    /// validator_address -> list of request hashes
    validator_requests: Table<address, vector<vector<u8>>>,
}

// === Events ===

public struct ValidationRequested has copy, drop {
    validator_address: address,
    agent_id: u64,
    request_uri: String,
    request_hash: vector<u8>,
}

public struct ValidationResponded has copy, drop {
    validator_address: address,
    agent_id: u64,
    request_hash: vector<u8>,
    response: u8,
    response_uri: String,
    response_hash: vector<u8>,
    tag: String,
}

// === Init ===

fun init(ctx: &mut TxContext) {
    transfer::share_object(ValidationRegistry {
        id: object::new(ctx),
        validations: table::new(ctx),
        agent_validations: table::new(ctx),
        validator_requests: table::new(ctx),
    });
}

// === Public Functions ===

/// Request validation from a specific validator.
/// Only the agent owner can request validation.
public fun validation_request(
    registry: &mut ValidationRegistry,
    identity_registry: &IdentityRegistry,
    agent_id: u64,
    validator_address: address,
    request_uri: String,
    request_hash: vector<u8>,
    ctx: &mut TxContext,
) {
    let sender = ctx.sender();
    let owner = identity_registry.get_agent_owner(agent_id);
    assert!(sender == owner, ENotOwner);

    // Create the validation entry (no response yet)
    let entry = ValidationEntry {
        validator_address,
        agent_id,
        response: 0,
        response_hash: vector[],
        tag: std::string::utf8(b""),
        last_update: 0,
        has_response: false,
    };

    // Store the entry
    if (registry.validations.contains(request_hash)) {
        // Update existing request (re-request)
        *registry.validations.borrow_mut(request_hash) = entry;
    } else {
        registry.validations.add(request_hash, entry);

        // Track in agent validations
        if (!registry.agent_validations.contains(agent_id)) {
            registry.agent_validations.add(agent_id, vector[]);
        };
        registry.agent_validations.borrow_mut(agent_id).push_back(request_hash);

        // Track in validator requests
        if (!registry.validator_requests.contains(validator_address)) {
            registry.validator_requests.add(validator_address, vector[]);
        };
        registry.validator_requests.borrow_mut(validator_address).push_back(request_hash);
    };

    event::emit(ValidationRequested {
        validator_address,
        agent_id,
        request_uri,
        request_hash,
    });
}

/// Validator submits a response to a validation request.
/// Only the designated validator can respond. Multiple responses allowed (progressive states).
public fun validation_response(
    registry: &mut ValidationRegistry,
    clock: &Clock,
    request_hash: vector<u8>,
    response: u8,
    response_uri: String,
    response_hash: vector<u8>,
    tag: String,
    ctx: &mut TxContext,
) {
    let sender = ctx.sender();

    assert!(registry.validations.contains(request_hash), ERequestNotFound);
    assert!(response <= types::max_response(), EInvalidResponse);

    let entry = registry.validations.borrow_mut(request_hash);
    assert!(entry.validator_address == sender, ENotValidator);

    // Update the entry with the response
    entry.response = response;
    entry.response_hash = response_hash;
    entry.tag = tag;
    entry.last_update = clock.timestamp_ms();
    entry.has_response = true;

    let agent_id = entry.agent_id;

    event::emit(ValidationResponded {
        validator_address: sender,
        agent_id,
        request_hash,
        response,
        response_uri,
        response_hash,
        tag,
    });
}

// === Public Read Functions ===

/// Get the validation status for a specific request hash.
public fun get_validation_status(
    registry: &ValidationRegistry,
    request_hash: vector<u8>,
): ValidationEntry {
    assert!(registry.validations.contains(request_hash), ERequestNotFound);
    *registry.validations.borrow(request_hash)
}

/// Get aggregated summary for an agent across specified validators with optional tag filter.
/// Returns (count, average_response).
/// Empty `validator_addresses` means all validators. Empty tag means no tag filtering.
public fun get_summary(
    registry: &ValidationRegistry,
    agent_id: u64,
    validator_addresses: vector<address>,
    tag: String,
): (u64, u8) {
    if (!registry.agent_validations.contains(agent_id)) {
        return (0, 0)
    };

    let request_hashes = registry.agent_validations.borrow(agent_id);
    let filter_validators = !validator_addresses.is_empty();
    let filter_tag = !tag.is_empty();

    let mut count: u64 = 0;
    let mut total_response: u64 = 0;

    let mut i = 0;
    let len = request_hashes.length();

    while (i < len) {
        let hash = &request_hashes[i];
        i = i + 1;

        if (!registry.validations.contains(*hash)) continue;

        let entry = registry.validations.borrow(*hash);
        if (!entry.has_response) continue;

        // Validator filter
        if (filter_validators && !validator_addresses.contains(&entry.validator_address)) continue;

        // Tag filter
        if (filter_tag && entry.tag != tag) continue;

        count = count + 1;
        total_response = total_response + (entry.response as u64);
    };

    if (count == 0) {
        (0, 0)
    } else {
        (count, ((total_response / count) as u8))
    }
}

/// Get all validation request hashes for an agent.
public fun get_agent_validations(
    registry: &ValidationRegistry,
    agent_id: u64,
): vector<vector<u8>> {
    if (!registry.agent_validations.contains(agent_id)) {
        return vector[]
    };
    *registry.agent_validations.borrow(agent_id)
}

/// Get all request hashes assigned to a validator.
public fun get_validator_requests(
    registry: &ValidationRegistry,
    validator_address: address,
): vector<vector<u8>> {
    if (!registry.validator_requests.contains(validator_address)) {
        return vector[]
    };
    *registry.validator_requests.borrow(validator_address)
}

// === ValidationEntry Accessors ===

public fun entry_validator(entry: &ValidationEntry): address { entry.validator_address }
public fun entry_agent_id(entry: &ValidationEntry): u64 { entry.agent_id }
public fun entry_response(entry: &ValidationEntry): u8 { entry.response }
public fun entry_response_hash(entry: &ValidationEntry): vector<u8> { entry.response_hash }
public fun entry_tag(entry: &ValidationEntry): String { entry.tag }
public fun entry_last_update(entry: &ValidationEntry): u64 { entry.last_update }
public fun entry_has_response(entry: &ValidationEntry): bool { entry.has_response }

// === Test Helpers ===

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}
