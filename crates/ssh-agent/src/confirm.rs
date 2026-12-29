//! Per-use confirmation of signatures (R-SSH-5, R-SSH-7; ADR 0023, `docs/architecture/ssh-confirm.md`).
//!
//! The agent calls [`Confirm::confirm`] before every signature. The CLI agent uses
//! [`AlwaysAllow`] (V1 behaviour); the macOS app passes an implementation that asks the user.
//! Everything here is plain data: no secrets, safe to show in a prompt. The peer and bind
//! details are hints from the client, never verified facts.

use vault_core::ssh::ssh_key::encoding::Decode;
use vault_core::ssh::ssh_key::{HashAlg, PublicKey};

/// What is known about the process on the other end of the socket. Hints, not proof.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct PeerInfo {
    /// Process id from the socket (`LOCAL_PEERPID` / `SO_PEERCRED`).
    pub pid: Option<u32>,
    /// Executable path or name, when a resolver could find it.
    pub program: Option<String>,
}

/// Destination details from `session-bind@openssh.com`, sent by `ssh` before it asks to sign.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SessionBind {
    /// `SHA256:…` fingerprint of the server's host key. Not signature-checked: a hint.
    pub host_key_fingerprint: String,
    /// The client says this agent connection is forwarded to another machine.
    pub forwarded: bool,
}

/// One request to sign, as shown to the user.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SignRequest {
    /// The key's title (SSH comment).
    pub title: String,
    /// `SHA256:…` fingerprint of the key.
    pub fingerprint: String,
    /// The requesting process.
    pub peer: PeerInfo,
    /// The destination, when the client sent a session bind.
    pub bind: Option<SessionBind>,
    /// How the user unlocked the vault for this very connection just before, if they did
    /// (ADR 0030). Given to one signature only.
    pub unlock: Unlock,
}

/// A client wants to use the agent's keys: it lists them, or asks for one that is not loaded.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KeysRequest {
    /// The requesting process.
    pub peer: PeerInfo,
    /// The destination, when the client sent a session bind. Never a forwarded one.
    pub bind: Option<SessionBind>,
}

/// How the user unlocked the vault in answer to a [`KeysRequest`].
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Unlock {
    /// Not at all: it was open already, or the user did not unlock it for this request.
    #[default]
    None,
    /// With the master password.
    Password,
    /// With biometrics (Touch ID).
    Biometric,
}

/// The user's answer.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Decision {
    /// Sign.
    Allow,
    /// Answer with a failure; the key stays loaded.
    Deny,
}

/// Decides whether a signature may be made. May block (a prompt); called on the connection's own
/// thread and never while the agent's key list is locked.
pub trait Confirm: Send + Sync {
    /// Asks about one signature.
    fn confirm(&self, request: &SignRequest) -> Decision;

    /// A client wants keys. A host whose vault is locked may ask the user to unlock it here, and
    /// loads the keys before it returns (ADR 0030). Not called for forwarded connections. The
    /// default does nothing (the CLI agent).
    fn keys_needed(&self, _request: &KeysRequest) -> Unlock {
        Unlock::None
    }
}

/// Always allows (the CLI agent, V1 behaviour).
pub struct AlwaysAllow;

impl Confirm for AlwaysAllow {
    fn confirm(&self, _: &SignRequest) -> Decision {
        Decision::Allow
    }
}

/// Resolves a pid to a program name. Platform code (it needs `unsafe` on macOS) lives outside this
/// crate, which forbids it.
pub trait ProgramResolver: Send + Sync {
    /// The program for `pid`, if it can be found.
    fn program(&self, pid: u32) -> Option<String>;
}

/// `SHA256:…` fingerprint of a public key blob.
pub fn fingerprint_of(blob: &[u8]) -> Option<String> {
    PublicKey::from_bytes(blob)
        .ok()
        .map(|k| k.fingerprint(HashAlg::Sha256).to_string())
}

/// Parses the body of `session-bind@openssh.com`: host key, session id, signature, forwarding flag.
pub fn parse_session_bind(body: &[u8]) -> Option<SessionBind> {
    let r = &mut &body[..];
    let host_key = Vec::<u8>::decode(r).ok()?;
    let _session_id = Vec::<u8>::decode(r).ok()?;
    let _signature = Vec::<u8>::decode(r).ok()?;
    let forwarded = u8::decode(r).ok()? != 0;
    if !r.is_empty() {
        return None;
    }
    Some(SessionBind {
        host_key_fingerprint: fingerprint_of(&host_key)?,
        forwarded,
    })
}

/// Name of the session-bind extension.
pub const SESSION_BIND: &str = "session-bind@openssh.com";
