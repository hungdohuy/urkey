//! The SSH agent the macOS app hosts (ADR 0023, `docs/architecture/ssh-confirm.md`).
//!
//! The keys live in Rust: `AgentHost::load_keys` copies them from an unlocked [`Core`] into the
//! agent, and locking that `Core` clears the agent in the same call, so a lock cannot leave keys
//! behind. Swift sees only titles, fingerprints and counts. Before every signature the agent calls
//! the Swift [`SshConfirmer`]; clients of the socket cannot add or remove keys.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use ssh_agent::{Agent, ClientKeys, Confirm, Decision, KeysRequest, SignRequest, Unlock};

use crate::{Core, CoreError, Result, failed};

/// What the user is asked about. Public data only (no key material). The program name is not
/// resolved here: Swift looks the pid up itself (`proc_pidpath`), which needs no `unsafe` in Rust.
#[derive(uniffi::Record)]
pub struct SshRequestInfo {
    /// The key's title.
    pub title: String,
    /// `SHA256:…` fingerprint of the key.
    pub fingerprint: String,
    /// Process id of the requester, when the system told us (a hint, not proof).
    pub pid: Option<u32>,
    /// Whether the client announced the connection is forwarded; `None` when it announced nothing.
    pub forwarded: Option<bool>,
    /// `SHA256:…` fingerprint of the server's host key, when announced (a hint).
    pub destination_fingerprint: Option<String>,
    /// How the user unlocked the vault for this very request just before, if they did.
    pub unlock: SshUnlock,
}

/// A local program wants SSH keys (ADR 0030). Public data only. Never a forwarded request.
#[derive(uniffi::Record)]
pub struct SshKeysRequest {
    /// Process id of the requester, when the system told us (a hint, not proof).
    pub pid: Option<u32>,
    /// `SHA256:…` fingerprint of the server's host key, when announced (a hint).
    pub destination_fingerprint: Option<String>,
}

/// How the user unlocked the vault in answer to an [`SshKeysRequest`].
#[derive(Clone, Copy, uniffi::Enum)]
pub enum SshUnlock {
    /// Not for this request: it was open already, or the user did not unlock it.
    None,
    /// With the master password.
    Password,
    /// With Touch ID.
    Biometric,
}

/// A loaded key as listed in Settings. Public data only.
#[derive(uniffi::Record)]
pub struct AgentKeyInfo {
    /// The key's title.
    pub title: String,
    /// `SHA256:…` fingerprint.
    pub fingerprint: String,
}

/// Implemented in Swift: asks the user and blocks until they answer (Swift applies the timeout
/// and answers `false` on it). Called on a connection thread, never on the main thread.
#[uniffi::export(with_foreign)]
pub trait SshConfirmer: Send + Sync {
    /// `true` to sign, `false` to refuse.
    fn confirm(&self, request: SshRequestInfo) -> bool;

    /// A local program wants keys. While the vault is locked Swift asks the user to unlock it and
    /// answers once the keys are loaded (or the user refused); while it is open, at once.
    fn keys_needed(&self, request: SshKeysRequest) -> SshUnlock;
}

struct ForeignConfirm(Arc<dyn SshConfirmer>);

impl Confirm for ForeignConfirm {
    fn confirm(&self, request: &SignRequest) -> Decision {
        let info = SshRequestInfo {
            title: request.title.clone(),
            fingerprint: request.fingerprint.clone(),
            pid: request.peer.pid,
            forwarded: request.bind.as_ref().map(|b| b.forwarded),
            destination_fingerprint: request
                .bind
                .as_ref()
                .map(|b| b.host_key_fingerprint.clone()),
            unlock: match request.unlock {
                Unlock::None => SshUnlock::None,
                Unlock::Password => SshUnlock::Password,
                Unlock::Biometric => SshUnlock::Biometric,
            },
        };
        if self.0.confirm(info) {
            Decision::Allow
        } else {
            Decision::Deny
        }
    }

    fn keys_needed(&self, request: &KeysRequest) -> Unlock {
        let answer = self.0.keys_needed(SshKeysRequest {
            pid: request.peer.pid,
            destination_fingerprint: request
                .bind
                .as_ref()
                .map(|b| b.host_key_fingerprint.clone()),
        });
        match answer {
            SshUnlock::None => Unlock::None,
            SshUnlock::Password => Unlock::Password,
            SshUnlock::Biometric => Unlock::Biometric,
        }
    }
}

struct Running {
    stop: Arc<AtomicBool>,
    socket: PathBuf,
}

/// The agent and its socket server. One per app.
#[derive(uniffi::Object)]
pub struct AgentHost {
    agent: Arc<Agent>,
    running: Mutex<Option<Running>>,
}

#[uniffi::export]
impl AgentHost {
    /// An agent with no keys that asks `confirmer` before every signature.
    #[uniffi::constructor]
    pub fn new(confirmer: Arc<dyn SshConfirmer>) -> Arc<Self> {
        Arc::new(Self {
            agent: Arc::new(Agent::with_policy(
                Arc::new(ForeignConfirm(confirmer)),
                ClientKeys::Refuse,
            )),
            running: Mutex::new(None),
        })
    }

    /// Listens on `socket_path`, with or without keys loaded (parent directory 0700, socket 0600, same-user peers only).
    pub fn start(&self, socket_path: String) -> Result<()> {
        let mut running = self.running.lock().map_err(|_| failed("invalid: agent"))?;
        if running.is_some() {
            return Err(failed("invalid: agent already running"));
        }
        let path = PathBuf::from(socket_path);
        let listener = ssh_agent::server::bind(&path).map_err(|e| CoreError::Failed {
            code: format!("invalid: agent socket ({})", e.kind()),
        })?;
        let stop = Arc::new(AtomicBool::new(false));
        let (agent, flag) = (Arc::clone(&self.agent), Arc::clone(&stop));
        thread::spawn(move || {
            let _ = ssh_agent::server::serve(listener, agent, flag);
        });
        *running = Some(Running { stop, socket: path });
        Ok(())
    }

    /// Stops listening, removes the socket file and drops every key.
    pub fn stop(&self) {
        if let Ok(mut running) = self.running.lock()
            && let Some(r) = running.take()
        {
            r.stop.store(true, Ordering::Relaxed);
            let _ = std::fs::remove_file(&r.socket);
        }
        self.agent.clear();
    }

    /// Replaces the agent's keys with the SSH keys of `core`'s unlocked vault (agent switch on,
    /// supported types only) and ties them to `core`: locking it clears them. Returns the count.
    pub fn load_keys(&self, core: Arc<Core>) -> Result<u32> {
        let keys = core.core()?.agent_keys()?;
        self.agent.clear();
        let mut loaded = 0u32;
        for key in keys {
            if self.agent.insert(key, None) {
                loaded += 1;
            }
        }
        if let Ok(mut slot) = core.agent.lock() {
            *slot = Some(Arc::clone(&self.agent));
        }
        Ok(loaded)
    }

    /// Drops every key now (Swift also calls this when it locks).
    pub fn clear(&self) {
        self.agent.clear();
    }

    /// The loaded keys, title and fingerprint only.
    pub fn keys(&self) -> Vec<AgentKeyInfo> {
        self.agent
            .identities()
            .into_iter()
            .map(|(title, fingerprint)| AgentKeyInfo { title, fingerprint })
            .collect()
    }

    /// Number of keys the agent holds.
    pub fn key_count(&self) -> u32 {
        u32::try_from(self.agent.len()).unwrap_or(u32::MAX)
    }

    /// Whether the socket server is running.
    pub fn is_running(&self) -> bool {
        self.running.lock().map(|r| r.is_some()).unwrap_or(false)
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicUsize;
    use sync_core::vault_core::ssh::ssh_key::LineEnding;
    use sync_core::vault_core::ssh::ssh_key::PrivateKey;
    use sync_core::vault_core::ssh::ssh_key::private::Ed25519Keypair;

    struct Fake {
        allow: AtomicBool,
        asked: AtomicUsize,
        needed: AtomicUsize,
        last: Mutex<Option<SshRequestInfo>>,
    }

    impl SshConfirmer for Fake {
        fn confirm(&self, request: SshRequestInfo) -> bool {
            self.asked.fetch_add(1, Ordering::SeqCst);
            *self.last.lock().unwrap() = Some(request);
            self.allow.load(Ordering::SeqCst)
        }
        fn keys_needed(&self, request: SshKeysRequest) -> SshUnlock {
            assert!(request.pid.is_some(), "the peer pid reaches the unlock");
            self.needed.fetch_add(1, Ordering::SeqCst);
            SshUnlock::None
        }
    }

    fn unlocked_core_with_keys() -> Arc<Core> {
        let device = r#"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#;
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA".into());
        core.create_account(
            "agent@example.test".into(),
            b"test-only password".to_vec(),
            device.into(),
            true,
        )
        .unwrap();
        let pem = PrivateKey::from(Ed25519Keypair::from_seed(&[9; 32]))
            .to_openssh(LineEnding::LF)
            .unwrap();
        let fields = crate::import_ssh(pem.as_bytes().to_vec(), Vec::new()).unwrap();
        let on = format!(r#"{{"schema":1,"type":"ssh_key","title":"deploy","fields":{fields}}}"#);
        core.save_item(String::new(), on, "2026-11-28T10:00:00Z".into())
            .unwrap();
        // A second key with the agent switch off must not be served.
        let mut off: serde_json::Value = serde_json::from_str(&fields).unwrap();
        off["agent"]["enabled"] = serde_json::Value::Bool(false);
        let off = format!(r#"{{"schema":1,"type":"ssh_key","title":"hidden","fields":{off}}}"#);
        core.save_item(String::new(), off, "2026-11-28T10:00:00Z".into())
            .unwrap();
        core
    }

    fn identities(sock: &std::path::Path) -> Vec<u8> {
        ssh_agent::server::request(sock, &[11]).unwrap()
    }

    #[test]
    fn the_hosted_agent_serves_only_agent_keys_asks_before_signing_and_empties_on_lock() {
        let dir =
            std::path::PathBuf::from("/tmp").join(format!("urkey-ffi-{}", std::process::id()));
        let sock = dir.join("agent.sock");
        let fake = Arc::new(Fake {
            allow: AtomicBool::new(false),
            asked: AtomicUsize::new(0),
            needed: AtomicUsize::new(0),
            last: Mutex::new(None),
        });
        let host = AgentHost::new(fake.clone());
        let core = unlocked_core_with_keys();

        // The switched-off key is skipped.
        assert_eq!(host.load_keys(core.clone()).unwrap(), 1);
        assert_eq!(host.keys().len(), 1);
        assert_eq!(host.keys()[0].title, "deploy");
        host.start(sock.to_string_lossy().into_owned()).unwrap();
        assert!(host.is_running());
        assert!(
            host.start(sock.to_string_lossy().into_owned()).is_err(),
            "second start refused"
        );

        let list = identities(&sock);
        assert_eq!(list[0], 12);
        assert_eq!(u32::from_be_bytes(list[1..5].try_into().unwrap()), 1);
        let blob_len = u32::from_be_bytes(list[5..9].try_into().unwrap()) as usize;
        let blob = list[9..9 + blob_len].to_vec();
        assert_eq!(fake.asked.load(Ordering::SeqCst), 0, "listing never asks");

        // Clients cannot empty or change the key set.
        assert_eq!(ssh_agent::server::request(&sock, &[19]).unwrap(), [5]);
        assert_eq!(host.key_count(), 1);

        let mut sign = vec![13];
        sign.extend_from_slice(&u32::try_from(blob.len()).unwrap().to_be_bytes());
        sign.extend_from_slice(&blob);
        sign.extend_from_slice(&4u32.to_be_bytes());
        sign.extend_from_slice(b"data");
        sign.extend_from_slice(&0u32.to_be_bytes());

        assert_eq!(
            ssh_agent::server::request(&sock, &sign).unwrap(),
            [5],
            "denied"
        );
        fake.allow.store(true, Ordering::SeqCst);
        assert_eq!(
            ssh_agent::server::request(&sock, &sign).unwrap()[0],
            14,
            "allowed"
        );
        assert_eq!(fake.asked.load(Ordering::SeqCst), 2);
        let last = fake.last.lock().unwrap().clone_info();
        assert_eq!(last.title, "deploy");
        assert!(last.fingerprint.starts_with("SHA256:"));
        assert!(last.pid.is_some(), "the peer pid reaches the prompt");
        assert_eq!(last.forwarded, None);

        // Locking the core empties the agent in the same call.
        core.lock();
        assert_eq!(host.key_count(), 0);
        // Swift is told that keys are wanted (it may ask for an unlock) on every list request.
        let needed = fake.needed.load(Ordering::SeqCst);
        assert_eq!(identities(&sock)[1..5], [0, 0, 0, 0]);
        assert_eq!(fake.needed.load(Ordering::SeqCst), needed + 1);
        assert_eq!(ssh_agent::server::request(&sock, &sign).unwrap(), [5]);

        host.stop();
        assert!(!host.is_running());
        assert!(!sock.exists(), "the socket file is removed");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_locked_core_gives_the_agent_no_keys() {
        let host = AgentHost::new(Arc::new(Fake {
            allow: AtomicBool::new(true),
            asked: AtomicUsize::new(0),
            needed: AtomicUsize::new(0),
            last: Mutex::new(None),
        }));
        match host.load_keys(Core::new("AAAAAAAAAAAAAAAAAAAAAA".into())) {
            Err(CoreError::Failed { code }) => assert_eq!(code, "locked"),
            Ok(_) => unreachable!("a locked core gave keys"),
        }
    }

    trait CloneInfo {
        fn clone_info(&self) -> SshRequestInfo;
    }
    impl CloneInfo for Option<SshRequestInfo> {
        fn clone_info(&self) -> SshRequestInfo {
            let i = self.as_ref().expect("a request was recorded");
            SshRequestInfo {
                title: i.title.clone(),
                fingerprint: i.fingerprint.clone(),
                pid: i.pid,
                forwarded: i.forwarded,
                destination_fingerprint: i.destination_fingerprint.clone(),
                unlock: i.unlock,
            }
        }
    }
}
