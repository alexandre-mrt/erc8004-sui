#[test_only]
module erc8004_sui::identity_tests;

use std::string;
use sui::test_scenario;
use erc8004_sui::identity_registry::{Self, IdentityRegistry, AgentIdentity};

const ADMIN: address = @0xA;
const USER_B: address = @0xB;

#[test]
fun test_register_agent() {
    let mut scenario = test_scenario::begin(ADMIN);

    // Init registry
    identity_registry::init_for_testing(scenario.ctx());

    // Register an agent
    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            vector[],
            vector[],
            scenario.ctx(),
        );
        assert!(identity_registry::next_agent_id(&registry) == 2);
        assert!(identity_registry::agent_exists(&registry, 1));
        assert!(identity_registry::get_agent_owner(&registry, 1) == ADMIN);
        test_scenario::return_shared(registry);
    };

    // Verify the agent object was transferred to ADMIN
    scenario.next_tx(ADMIN);
    {
        let agent = scenario.take_from_sender<AgentIdentity>();
        assert!(identity_registry::agent_id(&agent) == 1);
        assert!(identity_registry::agent_uri(&agent) == string::utf8(b"https://example.com/agent.json"));
        assert!(identity_registry::agent_wallet(&agent).is_none());
        scenario.return_to_sender(agent);
    };

    scenario.end();
}

#[test]
fun test_register_with_metadata() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        let keys = vector[string::utf8(b"version"), string::utf8(b"protocol")];
        let values = vector[b"1.0", b"a2a"];
        identity_registry::register(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            keys,
            values,
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    scenario.next_tx(ADMIN);
    {
        let agent = scenario.take_from_sender<AgentIdentity>();
        let key = string::utf8(b"version");
        assert!(identity_registry::has_metadata(&agent, &key));
        assert!(*identity_registry::get_metadata(&agent, &key) == b"1.0");
        scenario.return_to_sender(agent);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::identity_registry::EReservedKey)]
fun test_register_reserved_key_fails() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            vector[string::utf8(b"agentWallet")],
            vector[b"0x123"],
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::identity_registry::EMetadataMismatch)]
fun test_register_metadata_mismatch_fails() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            vector[string::utf8(b"key1"), string::utf8(b"key2")],
            vector[b"value1"],
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    scenario.end();
}

#[test]
fun test_set_agent_uri() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://old.com/agent.json"),
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    scenario.next_tx(ADMIN);
    {
        let mut agent = scenario.take_from_sender<AgentIdentity>();
        identity_registry::set_agent_uri(
            &mut agent,
            string::utf8(b"https://new.com/agent.json"),
            scenario.ctx(),
        );
        assert!(identity_registry::agent_uri(&agent) == string::utf8(b"https://new.com/agent.json"));
        scenario.return_to_sender(agent);
    };

    scenario.end();
}

#[test]
fun test_set_metadata() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    // Set metadata
    scenario.next_tx(ADMIN);
    {
        let mut agent = scenario.take_from_sender<AgentIdentity>();
        identity_registry::set_metadata(
            &mut agent,
            string::utf8(b"version"),
            b"2.0",
            scenario.ctx(),
        );
        let key = string::utf8(b"version");
        assert!(*identity_registry::get_metadata(&agent, &key) == b"2.0");
        scenario.return_to_sender(agent);
    };

    // Update existing metadata
    scenario.next_tx(ADMIN);
    {
        let mut agent = scenario.take_from_sender<AgentIdentity>();
        identity_registry::set_metadata(
            &mut agent,
            string::utf8(b"version"),
            b"3.0",
            scenario.ctx(),
        );
        let key = string::utf8(b"version");
        assert!(*identity_registry::get_metadata(&agent, &key) == b"3.0");
        scenario.return_to_sender(agent);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::identity_registry::EReservedKey)]
fun test_set_metadata_reserved_key_fails() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    scenario.next_tx(ADMIN);
    {
        let mut agent = scenario.take_from_sender<AgentIdentity>();
        identity_registry::set_metadata(
            &mut agent,
            string::utf8(b"agentWallet"),
            b"0x123",
            scenario.ctx(),
        );
        scenario.return_to_sender(agent);
    };

    scenario.end();
}

#[test]
fun test_agent_wallet() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    // Set wallet
    scenario.next_tx(ADMIN);
    {
        let mut agent = scenario.take_from_sender<AgentIdentity>();
        assert!(identity_registry::agent_wallet(&agent).is_none());

        identity_registry::set_agent_wallet(&mut agent, @0xCAFE, scenario.ctx());
        assert!(identity_registry::agent_wallet(&agent) == option::some(@0xCAFE));
        scenario.return_to_sender(agent);
    };

    // Unset wallet
    scenario.next_tx(ADMIN);
    {
        let mut agent = scenario.take_from_sender<AgentIdentity>();
        identity_registry::unset_agent_wallet(&mut agent, scenario.ctx());
        assert!(identity_registry::agent_wallet(&agent).is_none());
        scenario.return_to_sender(agent);
    };

    scenario.end();
}

#[test]
fun test_multiple_agents() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    // Register first agent
    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://agent1.com"),
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    // Register second agent (different user)
    scenario.next_tx(USER_B);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://agent2.com"),
            scenario.ctx(),
        );
        assert!(identity_registry::next_agent_id(&registry) == 3);
        assert!(identity_registry::get_agent_owner(&registry, 1) == ADMIN);
        assert!(identity_registry::get_agent_owner(&registry, 2) == USER_B);
        test_scenario::return_shared(registry);
    };

    scenario.end();
}

#[test]
fun test_transfer_agent_updates_owner_table() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        identity_registry::register_simple(
            &mut registry,
            string::utf8(b"https://example.com/agent.json"),
            scenario.ctx(),
        );
        test_scenario::return_shared(registry);
    };

    // ADMIN hands the agent over to USER_B
    scenario.next_tx(ADMIN);
    {
        let mut registry = scenario.take_shared<IdentityRegistry>();
        let agent = scenario.take_from_sender<AgentIdentity>();
        identity_registry::transfer_agent(&mut registry, agent, USER_B, scenario.ctx());
        // The owner table follows the object, in the same transaction
        assert!(identity_registry::get_agent_owner(&registry, 1) == USER_B);
        test_scenario::return_shared(registry);
    };

    // USER_B now holds the object and can mutate it
    scenario.next_tx(USER_B);
    {
        let mut agent = scenario.take_from_sender<AgentIdentity>();
        assert!(identity_registry::agent_id(&agent) == 1);
        identity_registry::set_agent_uri(
            &mut agent,
            string::utf8(b"https://example.com/agent-v2.json"),
            scenario.ctx(),
        );
        assert!(identity_registry::agent_uri(&agent) == string::utf8(b"https://example.com/agent-v2.json"));
        scenario.return_to_sender(agent);
    };

    scenario.end();
}

#[test]
#[expected_failure(abort_code = erc8004_sui::identity_registry::EInvalidAgentId)]
fun test_get_agent_owner_unknown_id_fails() {
    let mut scenario = test_scenario::begin(ADMIN);
    identity_registry::init_for_testing(scenario.ctx());

    scenario.next_tx(ADMIN);
    {
        let registry = scenario.take_shared<IdentityRegistry>();
        let _owner = identity_registry::get_agent_owner(&registry, 42);
        test_scenario::return_shared(registry);
    };

    scenario.end();
}
