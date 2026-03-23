/// Shared constants and error codes for the ERC-8004 Trustless Agents protocol.
module erc8004_sui::types;

// === Error Codes ===

/// Caller is not the owner of the agent identity
const ENotOwner: u64 = 1;
/// The provided agent ID does not exist in the registry
const EInvalidAgentId: u64 = 2;
/// Agent owner cannot submit feedback on their own agent
const ESelfFeedback: u64 = 3;
/// Value decimals must be between 0 and 18
const EInvalidDecimals: u64 = 4;
/// The specified feedback entry was not found
const EFeedbackNotFound: u64 = 5;
/// The feedback entry has already been revoked
const EAlreadyRevoked: u64 = 6;
/// Validation response must be between 0 and 100
const EInvalidResponse: u64 = 7;
/// The validation request was not found
const ERequestNotFound: u64 = 8;
/// Caller is not the designated validator
const ENotValidator: u64 = 9;
/// The metadata key "agentWallet" is reserved
const EReservedKey: u64 = 10;
/// Metadata keys and values vectors must have the same length
const EMetadataMismatch: u64 = 11;
/// Only the feedback submitter can revoke their feedback
const ENotFeedbackOwner: u64 = 12;

// === Constants ===

const MAX_VALUE_DECIMALS: u8 = 18;
const MAX_RESPONSE: u8 = 100;
const RESERVED_WALLET_KEY: vector<u8> = b"agentWallet";

// === Public Accessors ===

public fun e_not_owner(): u64 { ENotOwner }
public fun e_invalid_agent_id(): u64 { EInvalidAgentId }
public fun e_self_feedback(): u64 { ESelfFeedback }
public fun e_invalid_decimals(): u64 { EInvalidDecimals }
public fun e_feedback_not_found(): u64 { EFeedbackNotFound }
public fun e_already_revoked(): u64 { EAlreadyRevoked }
public fun e_invalid_response(): u64 { EInvalidResponse }
public fun e_request_not_found(): u64 { ERequestNotFound }
public fun e_not_validator(): u64 { ENotValidator }
public fun e_reserved_key(): u64 { EReservedKey }
public fun e_metadata_mismatch(): u64 { EMetadataMismatch }
public fun e_not_feedback_owner(): u64 { ENotFeedbackOwner }

public fun max_value_decimals(): u8 { MAX_VALUE_DECIMALS }
public fun max_response(): u8 { MAX_RESPONSE }
public fun reserved_wallet_key(): vector<u8> { RESERVED_WALLET_KEY }
