//! Per-use confirmation (R-SSH-5, R-SSH-7; ADR 0023). Keys are generated from fixed seeds
//! (test-only, never reused).
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use ssh_agent::confirm::{SESSION_BIND, fingerprint_of};
use ssh_agent::{
    Agent, ClientKeys, Confirm, Connection, Decision, PeerInfo, SessionBind, SignRequest,
};
use vault_core::ssh::AgentKey;
use vault_core::ssh::ssh_key::PrivateKey;
use vault_core::ssh::ssh_key::encoding::Encode;
use vault_core::ssh::ssh_key::private::Ed25519Keypair;

const FAILURE: u8 = 5;
const SUCCESS: u8 = 6;

fn test_key(seed: u8, comment: &str) -> AgentKey {
    let key = PrivateKey::from(Ed25519Keypair::from_seed(&[seed; 32]));
    AgentKey::from_private_key(key, comment.to_owned()).unwrap()
}

/// Records every request and answers with a fixed decision.
struct Recorder {
    answer: Mutex<Decision>,
    seen: Mutex<Vec<SignRequest>>,
    agent: OnceLock<Arc<Agent>>,
}

impl Recorder {
    fn new(answer: Decision) -> Arc<Self> {
        Arc::new(Self {
            answer: Mutex::new(answer),
            seen: Mutex::new(Vec::new()),
            agent: OnceLock::new(),
        })
    }
    fn set(&self, answer: Decision) {
        *self.answer.lock().unwrap() = answer;
    }
    fn calls(&self) -> Vec<SignRequest> {
        self.seen.lock().unwrap().clone()
    }
}

impl Confirm for Recorder {
    fn confirm(&self, request: &SignRequest) -> Decision {
        // A prompt can take long: the agent must not hold its key list while it waits.
        if let Some(agent) = self.agent.get() {
            let _ = agent.len();
        }
        self.seen.lock().unwrap().push(request.clone());
        *self.answer.lock().unwrap()
    }
}

fn setup(answer: Decision, keys: ClientKeys) -> (Arc<Agent>, Arc<Recorder>, Vec<u8>, AgentKey) {
    let rec = Recorder::new(answer);
    let agent = Arc::new(Agent::with_policy(rec.clone(), keys));
    rec.agent.set(Arc::clone(&agent)).ok();
    let key = test_key(1, "work laptop");
    let blob = key.public_key_blob().unwrap();
    assert!(agent.insert(test_key(1, "work laptop"), None));
    (agent, rec, blob, key)
}

fn sign_request(blob: &[u8], data: &[u8]) -> Vec<u8> {
    let mut out = vec![13];
    let _ = blob.encode(&mut out);
    let _ = data.encode(&mut out);
    out.extend_from_slice(&0u32.to_be_bytes());
    out
}

fn signature_of(resp: &[u8]) -> &[u8] {
    assert_eq!(resp[0], 14, "a sign response");
    let len = u32::from_be_bytes(resp[1..5].try_into().unwrap()) as usize;
    &resp[5..5 + len]
}

#[test]
fn an_allowed_signature_is_valid_and_asks_once() {
    let (agent, rec, blob, key) = setup(Decision::Allow, ClientKeys::Refuse);
    let resp = agent.handle(&sign_request(&blob, b"data"));
    key.verify(b"data", signature_of(&resp)).unwrap();
    let calls = rec.calls();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].title, "work laptop");
    assert_eq!(calls[0].fingerprint, fingerprint_of(&blob).unwrap());
    assert!(calls[0].fingerprint.starts_with("SHA256:"));
}

#[test]
fn a_denied_signature_fails_but_the_key_stays_loaded() {
    let (agent, rec, blob, key) = setup(Decision::Deny, ClientKeys::Refuse);
    assert_eq!(agent.handle(&sign_request(&blob, b"data")), [FAILURE]);
    assert_eq!(agent.len(), 1);
    rec.set(Decision::Allow);
    let resp = agent.handle(&sign_request(&blob, b"again"));
    key.verify(b"again", signature_of(&resp)).unwrap();
    assert_eq!(rec.calls().len(), 2, "asked again for every use");
}

#[test]
fn listing_and_unknown_keys_never_ask() {
    let (agent, rec, blob, _) = setup(Decision::Allow, ClientKeys::Refuse);
    assert_eq!(agent.handle(&[11])[0], 12);
    let mut other = blob.clone();
    other[10] ^= 1;
    assert_eq!(agent.handle(&sign_request(&other, b"x")), [FAILURE]);
    assert!(rec.calls().is_empty());
}

#[test]
fn the_peer_and_the_announced_destination_reach_the_prompt() {
    let (agent, rec, blob, _) = setup(Decision::Allow, ClientKeys::Refuse);
    let mut conn = Connection::new(PeerInfo {
        pid: Some(4242),
        program: Some("/usr/bin/ssh".into()),
    });
    let mut ext = vec![27];
    let _ = SESSION_BIND.encode(&mut ext);
    let _ = blob.as_slice().encode(&mut ext); // host key
    let _ = b"session-id".as_slice().encode(&mut ext);
    let _ = b"signature".as_slice().encode(&mut ext);
    ext.push(1); // forwarded
    assert_eq!(agent.handle_from(&ext, &mut conn), [SUCCESS]);
    agent.handle_from(&sign_request(&blob, b"d"), &mut conn);
    let call = &rec.calls()[0];
    assert_eq!(call.peer.pid, Some(4242));
    assert_eq!(call.peer.program.as_deref(), Some("/usr/bin/ssh"));
    assert_eq!(
        call.bind,
        Some(SessionBind {
            host_key_fingerprint: fingerprint_of(&blob).unwrap(),
            forwarded: true,
        })
    );
}

#[test]
fn a_forwarded_connection_cannot_clear_the_flag_with_a_second_bind() {
    let (agent, rec, blob, _) = setup(Decision::Allow, ClientKeys::Refuse);
    let bind = |host: &AgentKey, forwarded: u8| {
        let mut ext = vec![27];
        let _ = SESSION_BIND.encode(&mut ext);
        let _ = host.public_key_blob().unwrap().as_slice().encode(&mut ext);
        let _ = b"session-id".as_slice().encode(&mut ext);
        let _ = b"signature".as_slice().encode(&mut ext);
        ext.push(forwarded);
        ext
    };
    let (first, next) = (test_key(7, "host a"), test_key(8, "host b"));
    let mut conn = Connection::default();
    // The local ssh announces forwarding; the remote side then binds "not forwarded" (next hop).
    assert_eq!(agent.handle_from(&bind(&first, 1), &mut conn), [SUCCESS]);
    assert_eq!(agent.handle_from(&bind(&next, 0), &mut conn), [SUCCESS]);
    agent.handle_from(&sign_request(&blob, b"d"), &mut conn);
    let seen = rec.calls()[0].bind.clone().unwrap();
    assert!(seen.forwarded, "still forwarded");
    assert_eq!(
        seen.host_key_fingerprint,
        fingerprint_of(&next.public_key_blob().unwrap()).unwrap()
    );
    // Another connection is not affected.
    let mut other = Connection::default();
    assert_eq!(agent.handle_from(&bind(&next, 0), &mut other), [SUCCESS]);
    agent.handle_from(&sign_request(&blob, b"d"), &mut other);
    assert!(!rec.calls()[1].bind.clone().unwrap().forwarded);
}

#[test]
fn a_bad_session_bind_is_refused_and_not_remembered() {
    let (agent, rec, blob, _) = setup(Decision::Allow, ClientKeys::Refuse);
    let mut conn = Connection::default();
    for body in [
        vec![],
        vec![0, 0, 0, 9, 1],
        {
            // host key that is not a key
            let mut b = Vec::new();
            let _ = b"junk".as_slice().encode(&mut b);
            let _ = b"s".as_slice().encode(&mut b);
            let _ = b"g".as_slice().encode(&mut b);
            b.push(0);
            b
        },
        {
            // trailing bytes
            let mut b = Vec::new();
            let _ = blob.as_slice().encode(&mut b);
            let _ = b"s".as_slice().encode(&mut b);
            let _ = b"g".as_slice().encode(&mut b);
            b.extend_from_slice(&[0, 9]);
            b
        },
    ] {
        let mut ext = vec![27];
        let _ = SESSION_BIND.encode(&mut ext);
        ext.extend_from_slice(&body);
        assert_eq!(agent.handle_from(&ext, &mut conn), [FAILURE]);
    }
    agent.handle_from(&sign_request(&blob, b"d"), &mut conn);
    assert_eq!(rec.calls()[0].bind, None);
}

#[test]
fn other_extensions_are_refused() {
    let (agent, _, _, _) = setup(Decision::Allow, ClientKeys::Refuse);
    let mut ext = vec![27];
    let _ = "query".encode(&mut ext);
    assert_eq!(agent.handle(&ext), [FAILURE]);
}

#[test]
fn an_agent_fed_by_the_host_refuses_key_changes_from_clients() {
    let (agent, _, blob, key) = setup(Decision::Allow, ClientKeys::Refuse);
    let add = ssh_agent::protocol::add_identity_request(key.private_key(), 60).unwrap();
    assert_eq!(agent.handle(&add), [FAILURE]);
    let mut remove = vec![18];
    let _ = blob.as_slice().encode(&mut remove);
    assert_eq!(agent.handle(&remove), [FAILURE]);
    assert_eq!(agent.handle(&[19]), [FAILURE]);
    assert_eq!(agent.len(), 1, "nothing was added or removed");
}

#[test]
fn the_cli_policy_still_lets_clients_change_keys() {
    let agent = Agent::new();
    let key = test_key(2, "cli");
    let add = ssh_agent::protocol::add_identity_request(key.private_key(), 60).unwrap();
    assert_eq!(agent.handle(&add), [SUCCESS]);
    assert_eq!(agent.handle(&[19]), [SUCCESS]);
    assert!(agent.is_empty());
}

#[test]
fn the_host_can_insert_expire_and_clear_keys() {
    let agent = Agent::with_policy(Recorder::new(Decision::Allow), ClientKeys::Refuse);
    assert!(agent.insert(test_key(3, "a"), None));
    assert!(agent.insert(test_key(4, "b"), Some(Duration::from_millis(30))));
    assert_eq!(agent.len(), 2);
    std::thread::sleep(Duration::from_millis(60));
    assert_eq!(agent.len(), 1);
    agent.clear();
    assert!(agent.is_empty());
}
