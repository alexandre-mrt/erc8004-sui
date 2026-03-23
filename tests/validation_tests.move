#[test_only]
module erc8004_sui::validation_tests;

use std::string;
use sui::test_scenario;
use sui::clock;
use erc8004_sui::identity_registry::{Self, IdentityRegistry};
use erc8004_sui::validation_registry::{Self, ValidationRegistry};

const AGENT_OWNER: address = @0xA;
const VALIDATOR_1: address = @0xB;
const VALIDATOR_2: address = @0xC;
const RANDOM_USER: address = @0xD;

fun setup_with_agent(scenario: &mut test_scenario::Scenario) {
    identity_registry::init_for_testing(scenario.ctx());
    validation_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(AGENT_OWNER);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };
}

#[test]
fun test_validation_request() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut val_reg = scenario.take_shared<ValidationRegistry>();

        validation_registry::validation_request(
            &mut val_reg,
            &identity_reg,
            1,
            VALIDATOR_1,
            string::utf8(b"https://request.com/evidence"),
            b"request_hash_1",
            scenario.ctx(),
        );

        // Verify request was stored
        let hashes = validation_registry::get_agent_validations(&val_reg, 1);
        assert!(hashes.length() == 1);
        assert!(hashes[0] == b"request_hash_1");

        // Verify validator tracking
        let val_hashes = validation_registry::get_validator_requests(&val_reg, VALIDATOR_1);
        assert!(val_hashes.length() == 1);

        // Check status (no response yet)
        let entry = validation_registry::get_validation_status(&val_reg, b"request_hash_1");
        assert!(validation_registry::entry_validator(&entry) == VALIDATOR_1);
        assert!(validation_registry::entry_agent_id(&entry) == 1);
        assert!(!validation_registry::entry_has_response(&entry));

        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::validation_registry::ENotOwner)]
fun test_validation_request_not_owner_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(RANDOM_USER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut val_reg = scenario.take_shared<ValidationRegistry>();

        validation_registry::validation_request(
            &mut val_reg,
            &identity_reg,
            1,
            VALIDATOR_1,
            string::utf8(b"https://request.com"),
            b"hash",
            scenario.ctx(),
        );

        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
fun test_validation_response() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Create request
    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut val_reg = scenario.take_shared<ValidationRegistry>();

        validation_registry::validation_request(
            &mut val_reg,
            &identity_reg,
            1,
            VALIDATOR_1,
            string::utf8(b"https://request.com"),
            b"req_hash",
            scenario.ctx(),
        );

        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(val_reg);
    };

    // Validator responds
    scenario.next_tx(VALIDATOR_1);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());

        validation_registry::validation_response(
            &mut val_reg,
            &clk,
            b"req_hash",
            95,
            string::utf8(b"https://evidence.com/report"),
            b"response_hash",
            string::utf8(b"security"),
            scenario.ctx(),
        );

        let entry = validation_registry::get_validation_status(&val_reg, b"req_hash");
        assert!(validation_registry::entry_response(&entry) == 95);
        assert!(validation_registry::entry_has_response(&entry));
        assert!(validation_registry::entry_tag(&entry) == string::utf8(b"security"));

        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::validation_registry::ENotValidator)]
fun test_validation_response_wrong_validator_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        validation_registry::validation_request(
            &mut val_reg, &identity_reg, 1, VALIDATOR_1,
            string::utf8(b""), b"req_hash", scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(val_reg);
    };

    // Wrong validator tries to respond
    scenario.next_tx(VALIDATOR_2);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());

        validation_registry::validation_response(
            &mut val_reg, &clk, b"req_hash", 50,
            string::utf8(b""), b"", string::utf8(b""),
            scenario.ctx(),
        );

        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::validation_registry::EInvalidResponse)]
fun test_validation_response_over_100_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        validation_registry::validation_request(
            &mut val_reg, &identity_reg, 1, VALIDATOR_1,
            string::utf8(b""), b"req_hash", scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(val_reg);
    };

    scenario.next_tx(VALIDATOR_1);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());

        validation_registry::validation_response(
            &mut val_reg, &clk, b"req_hash", 101,
            string::utf8(b""), b"", string::utf8(b""),
            scenario.ctx(),
        );

        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::validation_registry::ERequestNotFound)]
fun test_validation_response_nonexistent_request_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(VALIDATOR_1);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());

        validation_registry::validation_response(
            &mut val_reg, &clk, b"nonexistent_hash", 50,
            string::utf8(b""), b"", string::utf8(b""),
            scenario.ctx(),
        );

        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
fun test_progressive_validation() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        validation_registry::validation_request(
            &mut val_reg, &identity_reg, 1, VALIDATOR_1,
            string::utf8(b""), b"req_hash", scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(val_reg);
    };

    // First response
    scenario.next_tx(VALIDATOR_1);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());

        validation_registry::validation_response(
            &mut val_reg, &clk, b"req_hash", 50,
            string::utf8(b""), b"", string::utf8(b"partial"),
            scenario.ctx(),
        );

        let entry = validation_registry::get_validation_status(&val_reg, b"req_hash");
        assert!(validation_registry::entry_response(&entry) == 50);

        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    // Updated response (progressive)
    scenario.next_tx(VALIDATOR_1);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());

        validation_registry::validation_response(
            &mut val_reg, &clk, b"req_hash", 100,
            string::utf8(b""), b"", string::utf8(b"complete"),
            scenario.ctx(),
        );

        let entry = validation_registry::get_validation_status(&val_reg, b"req_hash");
        assert!(validation_registry::entry_response(&entry) == 100);
        assert!(validation_registry::entry_tag(&entry) == string::utf8(b"complete"));

        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
fun test_get_summary() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Request validation from two validators
    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        validation_registry::validation_request(
            &mut val_reg, &identity_reg, 1, VALIDATOR_1,
            string::utf8(b""), b"hash_1", scenario.ctx(),
        );
        validation_registry::validation_request(
            &mut val_reg, &identity_reg, 1, VALIDATOR_2,
            string::utf8(b""), b"hash_2", scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(val_reg);
    };

    // Validator 1 responds
    scenario.next_tx(VALIDATOR_1);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());
        validation_registry::validation_response(
            &mut val_reg, &clk, b"hash_1", 80,
            string::utf8(b""), b"", string::utf8(b"audit"),
            scenario.ctx(),
        );
        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    // Validator 2 responds
    scenario.next_tx(VALIDATOR_2);
    {
        let mut val_reg = scenario.take_shared<ValidationRegistry>();
        let clk = clock::create_for_testing(scenario.ctx());
        validation_registry::validation_response(
            &mut val_reg, &clk, b"hash_2", 100,
            string::utf8(b""), b"", string::utf8(b"audit"),
            scenario.ctx(),
        );
        clock::destroy_for_testing(clk);
        test_scenario::return_shared(val_reg);
    };

    // Check summary
    scenario.next_tx(AGENT_OWNER);
    {
        let val_reg = scenario.take_shared<ValidationRegistry>();
        let (count, avg) = validation_registry::get_summary(
            &val_reg, 1, vector[], string::utf8(b""),
        );
        assert!(count == 2);
        assert!(avg == 90); // (80 + 100) / 2

        // Filter by validator
        let (count2, avg2) = validation_registry::get_summary(
            &val_reg, 1, vector[VALIDATOR_1], string::utf8(b""),
        );
        assert!(count2 == 1);
        assert!(avg2 == 80);

        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}

#[test]
fun test_empty_registries() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(AGENT_OWNER);
    {
        let val_reg = scenario.take_shared<ValidationRegistry>();

        let hashes = validation_registry::get_agent_validations(&val_reg, 999);
        assert!(hashes.is_empty());

        let val_hashes = validation_registry::get_validator_requests(&val_reg, @0xFF);
        assert!(val_hashes.is_empty());

        let (count, avg) = validation_registry::get_summary(
            &val_reg, 999, vector[], string::utf8(b""),
        );
        assert!(count == 0);
        assert!(avg == 0);

        test_scenario::return_shared(val_reg);
    };

    scenario.end();
}
