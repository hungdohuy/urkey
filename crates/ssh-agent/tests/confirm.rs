//! Per-use confirmation (R-SSH-5, R-SSH-7; ADR 0023). Keys are generated from fixed seeds
//! (test-only, never reused).
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use ssh_agent::confirm::{SESSION_BIND, fingerprint_of};
use ssh_agent::{
    Agent, ClientKeys, Confirm, Connection, Decision, KeysRequest, PeerInfo, SessionBind,
    SignRequest, Unlock,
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

// ---------------------------------------------------------------- unlock on request (ADR 0030)

/// A host whose vault is locked: when asked for keys it "unlocks" and loads one, or refuses.
struct LockedHost {
    unlock: Unlock,
    agent: OnceLock<Arc<Agent>>,
    asked: Mutex<Vec<KeysRequest>>,
    signed: Mutex<Vec<Unlock>>,
}

impl Confirm for LockedHost {
    fn confirm(&self, request: &SignRequest) -> Decision {
        self.signed.lock().unwrap().push(request.unlock);
        Decision::Allow
    }
    fn keys_needed(&self, request: &KeysRequest) -> Unlock {
        let agent = self.agent.get().unwrap();
        if !agent.is_empty() {
            return Unlock::None; // open already
        }
        self.asked.lock().unwrap().push(request.clone());
        if self.unlock != Unlock::None {
            agent.insert(test_key(1, "work laptop"), None);
        }
        self.unlock
    }
}

fn locked(unlock: Unlock) -> (Arc<Agent>, Arc<LockedHost>, Vec<u8>) {
    let host = Arc::new(LockedHost {
        unlock,
        agent: OnceLock::new(),
        asked: Mutex::new(Vec::new()),
        signed: Mutex::new(Vec::new()),
    });
    let agent = Arc::new(Agent::with_policy(host.clone(), ClientKeys::Refuse));
    host.agent.set(Arc::clone(&agent)).ok();
    (agent, host, test_key(1, "x").public_key_blob().unwrap())
}

fn bind_request(host: &AgentKey, forwarded: u8) -> Vec<u8> {
    let mut ext = vec![27];
    let _ = SESSION_BIND.encode(&mut ext);
    let _ = host.public_key_blob().unwrap().as_slice().encode(&mut ext);
    let _ = b"session-id".as_slice().encode(&mut ext);
    let _ = b"signature".as_slice().encode(&mut ext);
    ext.push(forwarded);
    ext
}

#[test]
fn listing_while_locked_unlocks_and_counts_for_one_signature_of_that_connection() {
    let (agent, host, blob) = locked(Unlock::Biometric);
    let server = test_key(7, "server");
    let mut conn = Connection::new(PeerInfo {
        pid: Some(4242),
        program: None,
    });
    assert_eq!(
        agent.handle_from(&bind_request(&server, 0), &mut conn),
        [SUCCESS]
    );
    // The same list request that found no keys is answered with them: `ssh` need not try again.
    let list = agent.handle_from(&[11], &mut conn);
    assert_eq!(list[1..5], [0, 0, 0, 1]);
    let asked = host.asked.lock().unwrap().clone();
    assert_eq!(asked.len(), 1);
    assert_eq!(
        asked[0].peer.pid,
        Some(4242),
        "the prompt can name who asks"
    );
    assert_eq!(
        asked[0].bind.as_ref().unwrap().host_key_fingerprint,
        fingerprint_of(&server.public_key_blob().unwrap()).unwrap()
    );
    // Another connection does not profit from it.
    agent.handle_from(&sign_request(&blob, b"d"), &mut Connection::default());
    agent.handle_from(&sign_request(&blob, b"d"), &mut conn);
    agent.handle_from(&sign_request(&blob, b"d"), &mut conn);
    assert_eq!(
        *host.signed.lock().unwrap(),
        [Unlock::None, Unlock::Biometric, Unlock::None]
    );
    assert_eq!(host.asked.lock().unwrap().len(), 1);
}

#[test]
fn a_sign_request_for_a_key_that_is_not_loaded_asks_too() {
    let (agent, host, blob) = locked(Unlock::Password);
    assert_eq!(agent.handle(&sign_request(&blob, b"d"))[0], 14);
    assert_eq!(*host.signed.lock().unwrap(), [Unlock::Password]);
}

#[test]
fn a_refused_unlock_serves_nothing() {
    let (agent, host, blob) = locked(Unlock::None);
    assert_eq!(agent.handle(&[11])[1..5], [0, 0, 0, 0]);
    assert_eq!(agent.handle(&sign_request(&blob, b"d")), [FAILURE]);
    assert!(host.signed.lock().unwrap().is_empty());
}

#[test]
fn a_forwarded_or_unclear_connection_never_raises_the_unlock() {
    let (agent, host, blob) = locked(Unlock::Biometric);
    let mut forwarded = Connection::default();
    agent.handle_from(&bind_request(&test_key(7, "a"), 1), &mut forwarded);
    agent.handle_from(&bind_request(&test_key(8, "b"), 0), &mut forwarded);
    let mut unclear = Connection::default();
    let mut bad = vec![27];
    let _ = SESSION_BIND.encode(&mut bad);
    bad.extend_from_slice(&[0, 0, 0, 9, 1]);
    assert_eq!(agent.handle_from(&bad, &mut unclear), [FAILURE]);
    for conn in [&mut forwarded, &mut unclear] {
        assert_eq!(agent.handle_from(&[11], conn)[1..5], [0, 0, 0, 0]);
        assert_eq!(
            agent.handle_from(&sign_request(&blob, b"d"), conn),
            [FAILURE]
        );
    }
    assert!(host.asked.lock().unwrap().is_empty());
}
