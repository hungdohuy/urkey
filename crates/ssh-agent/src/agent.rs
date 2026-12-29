//! Agent state: keys in memory, each with an optional expiry.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use vault_core::ssh::AgentKey;

use crate::confirm::{
    self, AlwaysAllow, Confirm, Decision, KeysRequest, PeerInfo, SESSION_BIND, SessionBind,
    SignRequest, Unlock,
};
use crate::protocol::{self, Request, msg};

/// How long an unlock made for a connection still counts for its next signature (ADR 0030).
const UNLOCK_VALID: Duration = Duration::from_secs(30);

struct Entry {
    key: AgentKey,
    blob: Vec<u8>,
    expires: Option<Instant>,
}

/// May clients of the socket change the key set (add, remove, remove all)?
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClientKeys {
    /// Yes (the CLI agent, like any ssh-agent).
    Allow,
    /// No: the key set is fed only by the host (the app agent, ADR 0023), so a process on the
    /// socket can neither add its own key nor remove the user's.
    Refuse,
}

/// Per-connection state: who is asking and the destination the client announced.
#[derive(Clone, Debug, Default)]
pub struct Connection {
    /// The peer process (hints).
    pub peer: PeerInfo,
    bind: Option<SessionBind>,
    /// A session bind that could not be read: the connection may be a forwarded one.
    unclear_bind: bool,
    /// The user unlocked the vault for this connection, and when. Taken by the next signature.
    unlock: Option<(Unlock, Instant)>,
}

impl Connection {
    /// A connection from `peer`.
    pub fn new(peer: PeerInfo) -> Self {
        Self {
            peer,
            ..Self::default()
        }
    }

    fn is_forwarded(&self) -> bool {
        self.bind.as_ref().is_some_and(|b| b.forwarded)
    }

    /// The unlock made for this connection, once and only while it is fresh.
    fn take_unlock(&mut self) -> Unlock {
        self.unlock
            .take()
            .filter(|(_, at)| at.elapsed() < UNLOCK_VALID)
            .map_or(Unlock::None, |(unlock, _)| unlock)
    }
}

/// The agent. Keys are wiped (by `ssh-key`) when removed, expired or dropped.
pub struct Agent {
    keys: Mutex<Vec<Entry>>,
    confirm: Arc<dyn Confirm>,
    client_keys: ClientKeys,
}

impl Default for Agent {
    fn default() -> Self {
        Self::new()
    }
}

fn failure() -> Vec<u8> {
    vec![msg::FAILURE]
}

impl Agent {
    /// A new, empty agent that signs without asking and lets clients change its keys.
    pub fn new() -> Self {
        Self::with_policy(Arc::new(AlwaysAllow), ClientKeys::Allow)
    }

    /// A new, empty agent with a confirmation hook and a rule for key changes by clients.
    pub fn with_policy(confirm: Arc<dyn Confirm>, client_keys: ClientKeys) -> Self {
        Self {
            keys: Mutex::new(Vec::new()),
            confirm,
            client_keys,
        }
    }

    /// Adds a key (host side, not a client request). Replaces a key with the same public key.
    pub fn insert(&self, key: AgentKey, lifetime: Option<Duration>) -> bool {
        let Ok(blob) = key.public_key_blob() else {
            return false;
        };
        let expires = lifetime.map(|d| Instant::now() + d);
        self.with_keys(|keys| {
            keys.retain(|e| e.blob != blob);
            keys.push(Entry { key, blob, expires });
        });
        true
    }

    /// Title and `SHA256:` fingerprint of every loaded key, for a settings list (no key material).
    pub fn identities(&self) -> Vec<(String, String)> {
        self.with_keys(|keys| {
            keys.iter()
                .filter_map(|e| {
                    confirm::fingerprint_of(&e.blob).map(|fp| (e.key.comment().to_owned(), fp))
                })
                .collect()
        })
    }

    /// Removes every key (host side; locking the vault calls this).
    pub fn clear(&self) {
        self.with_keys(|keys| keys.clear());
    }

    fn with_keys<T>(&self, f: impl FnOnce(&mut Vec<Entry>) -> T) -> T {
        let mut guard = match self.keys.lock() {
            Ok(g) => g,
            Err(poisoned) => poisoned.into_inner(),
        };
        let now = Instant::now();
        guard.retain(|e| e.expires.is_none_or(|t| t > now));
        f(&mut guard)
    }

    /// Drops expired keys (also done on every request).
    pub fn purge_expired(&self) {
        self.with_keys(|_| ());
    }

    /// Number of loaded keys.
    pub fn len(&self) -> usize {
        self.with_keys(|k| k.len())
    }

    /// Whether no keys are loaded.
    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    /// Lets the host unlock its vault for this client (ADR 0030). A remote machine must not be able
    /// to raise an unlock window, so a forwarded connection only sees what is loaded; so does one
    /// whose announcement could not be read.
    fn ask_for_keys(&self, conn: &mut Connection) {
        if conn.is_forwarded() || conn.unclear_bind {
            return;
        }
        let unlock = self.confirm.keys_needed(&KeysRequest {
            peer: conn.peer.clone(),
            bind: conn.bind.clone(),
        });
        if unlock != Unlock::None {
            conn.unlock = Some((unlock, Instant::now()));
        }
    }

    fn title_of(&self, key_blob: &[u8]) -> Option<String> {
        self.with_keys(|keys| {
            keys.iter()
                .find(|e| e.blob == key_blob)
                .map(|e| e.key.comment().to_owned())
        })
    }

    /// Handles one request from an unknown peer (tests, tools).
    pub fn handle(&self, payload: &[u8]) -> Vec<u8> {
        self.handle_from(payload, &mut Connection::default())
    }

    /// Handles one request payload from `conn` and returns the response payload.
    pub fn handle_from(&self, payload: &[u8], conn: &mut Connection) -> Vec<u8> {
        let Ok(req) = protocol::parse_request(payload) else {
            return failure();
        };
        let may_change = self.client_keys == ClientKeys::Allow;
        match req {
            Request::List => {
                self.ask_for_keys(conn);
                self.with_keys(|keys| {
                    let ids: Vec<(Vec<u8>, String)> = keys
                        .iter()
                        .map(|e| (e.blob.clone(), e.key.comment().to_owned()))
                        .collect();
                    protocol::identities_answer(&ids)
                })
            }
            Request::Sign { key_blob, data, .. } => {
                // Look the key up, then ask with the key list unlocked: a prompt can take a while.
                // A client that knows the key already asks without listing first.
                let title = self.title_of(&key_blob).or_else(|| {
                    self.ask_for_keys(conn);
                    self.title_of(&key_blob)
                });
                let Some(title) = title else {
                    return failure();
                };
                let Some(fingerprint) = confirm::fingerprint_of(&key_blob) else {
                    return failure();
                };
                let request = SignRequest {
                    title,
                    fingerprint,
                    peer: conn.peer.clone(),
                    bind: conn.bind.clone(),
                    unlock: conn.take_unlock(),
                };
                if self.confirm.confirm(&request) != Decision::Allow {
                    return failure();
                }
                self.with_keys(|keys| {
                    match keys
                        .iter()
                        .find(|e| e.blob == key_blob)
                        .map(|e| e.key.sign(&data))
                    {
                        Some(Ok(sig)) => protocol::sign_response(&sig),
                        _ => failure(),
                    }
                })
            }
            Request::Extension { name, body } => {
                if name == SESSION_BIND {
                    match confirm::parse_session_bind(&body) {
                        Some(mut bind) => {
                            // Forwarding is sticky: `ssh` announces it first on a forwarded
                            // connection, and what follows comes from the remote machine, which
                            // must not be able to clear the flag (T-13, ADR 0028). A later bind is
                            // normal (the next hop), so it is still accepted.
                            bind.forwarded |= conn.is_forwarded();
                            conn.bind = Some(bind);
                            vec![msg::SUCCESS]
                        }
                        None => {
                            conn.unclear_bind = true;
                            failure()
                        }
                    }
                } else {
                    failure()
                }
            }
            Request::Add {
                key,
                lifetime,
                confirm,
            } => {
                if !may_change {
                    return failure();
                }
                if confirm {
                    // A client-requested confirm constraint is refused rather than ignored; the app
                    // agent confirms every signature by itself (ADR 0023).
                    return failure();
                }
                let comment = key.comment().as_str_lossy().to_owned();
                let Ok(agent_key) = AgentKey::from_private_key(*key, comment) else {
                    return failure();
                };
                let Ok(blob) = agent_key.public_key_blob() else {
                    return failure();
                };
                let expires = lifetime.map(|s| Instant::now() + Duration::from_secs(u64::from(s)));
                self.with_keys(|keys| {
                    keys.retain(|e| e.blob != blob);
                    keys.push(Entry {
                        key: agent_key,
                        blob,
                        expires,
                    });
                });
                vec![msg::SUCCESS]
            }
            Request::Remove { .. } | Request::RemoveAll if !may_change => failure(),
            Request::Remove { key_blob } => self.with_keys(|keys| {
                let before = keys.len();
                keys.retain(|e| e.blob != key_blob);
                if keys.len() < before {
                    vec![msg::SUCCESS]
                } else {
                    failure()
                }
            }),
            Request::RemoveAll => self.with_keys(|keys| {
                keys.clear();
                vec![msg::SUCCESS]
            }),
            Request::Unsupported(_) => failure(),
        }
    }
}
