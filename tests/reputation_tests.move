#[test_only]
module erc8004_sui::reputation_tests;

use std::string;
use sui::test_scenario;
use erc8004_sui::identity_registry::{Self, IdentityRegistry};
use erc8004_sui::reputation_registry::{Self, ReputationRegistry};

const AGENT_OWNER: address = @0xA;
const CLIENT_1: address = @0xB;
const CLIENT_2: address = @0xC;

/// Helper to set up registries and create an agent
fun setup_with_agent(scenario: &mut test_scenario::Scenario) {
    identity_registry::init_for_testing(scenario.ctx());
    reputation_registry::init_for_testing(scenario.ctx());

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
fun test_give_feedback() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Client gives feedback
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg,
            &identity_reg,
            1, // agent_id
            87, // value
            false, // is_negative
            0, // value_decimals
            string::utf8(b"starred"),
            string::utf8(b""),
            string::utf8(b""),
            string::utf8(b""),
            vector[],
            scenario.ctx(),
        );

        // Verify feedback was stored
        let entry = reputation_registry::read_feedback(&rep_reg, 1, CLIENT_1, 1);
        assert!(reputation_registry::feedback_value(&entry) == 87);
        assert!(!reputation_registry::feedback_is_negative(&entry));
        assert!(reputation_registry::feedback_value_decimals(&entry) == 0);
        assert!(reputation_registry::feedback_tag1(&entry) == string::utf8(b"starred"));
        assert!(!reputation_registry::feedback_is_revoked(&entry));

        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::reputation_registry::ESelfFeedback)]
fun test_self_feedback_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Owner tries to give feedback to own agent
    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg,
            &identity_reg,
            1,
            100,
            false,
            0,
            string::utf8(b"starred"),
            string::utf8(b""),
            string::utf8(b""),
            string::utf8(b""),
            vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::reputation_registry::EInvalidDecimals)]
fun test_invalid_decimals_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg,
            &identity_reg,
            1,
            100,
            false,
            19, // > 18, should fail
            string::utf8(b""),
            string::utf8(b""),
            string::utf8(b""),
            string::utf8(b""),
            vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_revoke_feedback() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Give feedback
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg,
            &identity_reg,
            1, 50, false, 0,
            string::utf8(b"starred"),
            string::utf8(b""),
            string::utf8(b""),
            string::utf8(b""),
            vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Revoke feedback
    scenario.next_tx(CLIENT_1);
    {
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::revoke_feedback(
            &mut rep_reg,
            1, // agent_id
            1, // feedback_index
            scenario.ctx(),
        );

        let entry = reputation_registry::read_feedback(&rep_reg, 1, CLIENT_1, 1);
        assert!(reputation_registry::feedback_is_revoked(&entry));

        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::reputation_registry::EAlreadyRevoked)]
fun test_double_revoke_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 50, false, 0,
            string::utf8(b"starred"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Revoke once
    scenario.next_tx(CLIENT_1);
    {
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::revoke_feedback(&mut rep_reg, 1, 1, scenario.ctx());
        test_scenario::return_shared(rep_reg);
    };

    // Revoke again - should fail
    scenario.next_tx(CLIENT_1);
    {
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::revoke_feedback(&mut rep_reg, 1, 1, scenario.ctx());
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_get_summary() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Client 1 gives positive feedback
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 80, false, 0,
            string::utf8(b"starred"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Client 2 gives positive feedback
    scenario.next_tx(CLIENT_2);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 90, false, 0,
            string::utf8(b"starred"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Check summary
    scenario.next_tx(AGENT_OWNER);
    {
        let rep_reg = scenario.take_shared<ReputationRegistry>();
        let (count, value, is_negative, _decimals) = reputation_registry::get_summary(
            &rep_reg, 1, vector[], string::utf8(b""), string::utf8(b""),
        );
        assert!(count == 2);
        assert!(value == 170); // 80 + 90
        assert!(!is_negative);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_get_summary_with_tag_filter() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Feedback with tag "starred"
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 80, false, 0,
            string::utf8(b"starred"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Feedback with tag "uptime"
    scenario.next_tx(CLIENT_2);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 9977, false, 2,
            string::utf8(b"uptime"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Filter by "starred" only
    scenario.next_tx(AGENT_OWNER);
    {
        let rep_reg = scenario.take_shared<ReputationRegistry>();
        let (count, value, _, _) = reputation_registry::get_summary(
            &rep_reg, 1, vector[], string::utf8(b"starred"), string::utf8(b""),
        );
        assert!(count == 1);
        assert!(value == 80);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_get_summary_excludes_revoked() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Give feedback
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 50, false, 0,
            string::utf8(b""), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Revoke it
    scenario.next_tx(CLIENT_1);
    {
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::revoke_feedback(&mut rep_reg, 1, 1, scenario.ctx());
        test_scenario::return_shared(rep_reg);
    };

    // Summary should be empty
    scenario.next_tx(AGENT_OWNER);
    {
        let rep_reg = scenario.take_shared<ReputationRegistry>();
        let (count, _, _, _) = reputation_registry::get_summary(
            &rep_reg, 1, vector[], string::utf8(b""), string::utf8(b""),
        );
        assert!(count == 0);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_multiple_feedbacks_from_same_client() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // First feedback
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 50, false, 0,
            string::utf8(b"starred"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        assert!(reputation_registry::get_last_index(&rep_reg, 1, CLIENT_1) == 1);
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Second feedback from same client
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 75, false, 0,
            string::utf8(b"starred"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        assert!(reputation_registry::get_last_index(&rep_reg, 1, CLIENT_1) == 2);
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_get_clients() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 50, false, 0,
            string::utf8(b""), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    scenario.next_tx(CLIENT_2);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 60, false, 0,
            string::utf8(b""), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    scenario.next_tx(AGENT_OWNER);
    {
        let rep_reg = scenario.take_shared<ReputationRegistry>();
        let clients = reputation_registry::get_clients(&rep_reg, 1);
        assert!(clients.length() == 2);
        let c1 = CLIENT_1;
        let c2 = CLIENT_2;
        assert!(clients.contains(&c1));
        assert!(clients.contains(&c2));
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_negative_feedback_summary() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Positive feedback
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 30, false, 0,
            string::utf8(b""), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Negative feedback (larger)
    scenario.next_tx(CLIENT_2);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 50, true, 0,
            string::utf8(b""), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Summary should be net negative
    scenario.next_tx(AGENT_OWNER);
    {
        let rep_reg = scenario.take_shared<ReputationRegistry>();
        let (count, value, is_negative, _) = reputation_registry::get_summary(
            &rep_reg, 1, vector[], string::utf8(b""), string::utf8(b""),
        );
        assert!(count == 2);
        assert!(value == 20); // 50 - 30
        assert!(is_negative);
        test_scenario::return_shared(rep_reg);
    };

    scenario.end();
}

#[test]
fun test_append_response() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Client gives feedback
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        let mut rep_reg = scenario.take_shared<ReputationRegistry>();
        reputation_registry::give_feedback(
            &mut rep_reg, &identity_reg, 1, 50, false, 0,
            string::utf8(b"starred"), string::utf8(b""),
            string::utf8(b""), string::utf8(b""), vector[],
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
        test_scenario::return_shared(rep_reg);
    };

    // Owner responds (event-only, no state change to verify)
    scenario.next_tx(AGENT_OWNER);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        reputation_registry::append_response(
            &identity_reg,
            1,
            CLIENT_1,
            1,
            string::utf8(b"https://response.com"),
            b"hash123",
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::reputation_registry::ENotOwner)]
fun test_append_response_not_owner_fails() {
    let mut scenario = test_scenario::begin(AGENT_OWNER);
    setup_with_agent(&mut scenario);

    // Non-owner tries to respond
    scenario.next_tx(CLIENT_1);
    {
        let identity_reg = scenario.take_shared<IdentityRegistry>();
        reputation_registry::append_response(
            &identity_reg,
            1,
            CLIENT_1,
            1,
            string::utf8(b"https://response.com"),
            b"hash123",
            scenario.ctx(),
        );
        test_scenario::return_shared(identity_reg);
    };

    scenario.end();
}
