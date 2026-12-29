//! Platform-neutral client session for urkey (ADR 0019, R-NAT-1).
//!
//! One [`Core`] holds every key of one account on one device (VMK, item keys, account auth key,
//! Secret Key) and the sync state. Platform layers (the WASM binding for the web app, the Swift
//! binding for the Apple apps) receive display data and the exact bytes they must sign with the
//! device key or store; they never receive raw vault keys (overview §5, R-NAT-2). Concealed
//! values are withheld from item display data and released one at a time by
//! [`Core::reveal_field`]. Inputs and outputs are JSON strings or byte arrays.
//! Errors are short codes (`locked`, `decrypt`, `read_only`, `password_required`, `invalid: …`),
//! never secrets.
#![forbid(unsafe_code)]

/// Re-exported so binding crates can guard their own wrapper types (O-2).
pub use sync_core::vault_core::crypto_core::assert_not_debug;

use std::collections::HashSet;

use serde::Serialize;
use serde_json::{Value, json};
use sync_core::vault_core::account::{
    self, NewAccount, RecoverySetup, Rotation, UnlockKeysChange, Unlocked,
};
use sync_core::vault_core::b64::{self, B64};
use sync_core::vault_core::crypto_core::container::Context;
use sync_core::vault_core::crypto_core::encoding;
use sync_core::vault_core::crypto_core::ids::{AccountId, DeviceId, ItemId, KdfSalt, VmkId};
use sync_core::vault_core::crypto_core::kdf::KdfParams;
use sync_core::vault_core::crypto_core::secret::{
    AccountSecretKey, BiometricUnlockKey, RecoveryKey,
};
use sync_core::vault_core::crypto_core::sign;
use sync_core::vault_core::domain::{self, Rank};
use sync_core::vault_core::generator::{self, PassphraseOptions, PasswordOptions};
use sync_core::vault_core::item::{Content, Item, TotpConfig, VaultFields};
use sync_core::vault_core::record::{self, VaultKey};
use sync_core::vault_core::search;
use sync_core::vault_core::totp::{self, Totp};
use sync_core::vault_core::wire::{
    AccountState, ChangesResponse, DeviceInfo, PreloginResponse, PushRequest, PushResponse,
    RecoveryKeyPayload, SignedRequest,
};
use sync_core::vault_core::{VaultError, export, ssh};
use sync_core::{PullOutcome, Resolution, RotationSnapshot, SyncState, Write};
use zeroize::Zeroizing;

/// A short, non-secret error code: `locked`, `decrypt`, `read_only`, `password_required` or
/// `invalid: …`.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("{0}")]
pub struct CoreError(String);

impl CoreError {
    /// The error code shown to the platform layer.
    pub fn code(&self) -> &str {
        &self.0
    }
}

pub type Result<T> = std::result::Result<T, CoreError>;

fn err(code: &str) -> CoreError {
    CoreError(code.to_owned())
}

fn verr(e: VaultError) -> CoreError {
    match e {
        VaultError::Crypto(sync_core::vault_core::crypto_core::CryptoError::Decrypt) => {
            err("decrypt")
        }
        VaultError::UnsupportedSchema => err("read_only"),
        other => err(&format!("invalid: {other}")),
    }
}

fn to_json<T: Serialize>(v: &T) -> Result<String> {
    serde_json::to_string(v).map_err(|_| err("invalid: serialization"))
}

fn from_json<T: serde::de::DeserializeOwned>(s: &str) -> Result<T> {
    serde_json::from_str(s).map_err(|_| err("invalid: malformed input"))
}

fn bytes(s: &str) -> Result<Vec<u8>> {
    b64::decode(s).map_err(|_| err("invalid: base64"))
}

fn arr32(s: &str) -> Result<[u8; 32]> {
    bytes(s)?.try_into().map_err(|_| err("invalid: length"))
}

/// Version of the urkey core.
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_owned()
}

/// The host of a URL or domain as shown to a person (lower case, punycode, no userinfo, port or
/// trailing dot); empty when there is none. See `domain::display_host`.
pub fn display_host(url_or_host: &str) -> String {
    domain::display_host(url_or_host)
}

/// The registrable domain (eTLD+1) of a URL or host for display; empty for an IP literal, a
/// public suffix, a single label or no host.
pub fn display_site(url_or_host: &str) -> String {
    domain::registrable_domain(&domain::display_host(url_or_host)).unwrap_or_default()
}

enum PendingChange {
    Unlock(UnlockKeysChange),
    /// The new Recovery Key was shown once; only its public half and envelope (ciphertext) are
    /// kept, for a vault without a server.
    Recovery(RecoveryKeyPayload),
    Rekey(Rotation),
    Recover(RecoverySetup),
}

/// What the unlocked core holds (biometric unlock design §2.2, crypto §8.4).
// One value per core; boxing would only scatter secret memory.
#[allow(clippy::large_enum_variant)]
enum Session {
    /// Unlocked with the master password and Secret Key: vault key and account auth key.
    Full(Unlocked),
    /// Unlocked with the biometric wrap: the vault key only, never the auth key or the Secret
    /// Key. Everything that needs them returns `password_required`.
    VaultOnly(VaultKey),
}

impl Session {
    fn vault(&self) -> &VaultKey {
        match self {
            Session::Full(u) => &u.vault,
            Session::VaultOnly(v) => v,
        }
    }
}

/// The vault key of a session, or `locked`. A free function so callers can keep borrowing the
/// other fields of the core (the sync state) at the same time.
fn session_vault(session: &Option<Session>) -> Result<&VaultKey> {
    session
        .as_ref()
        .map(Session::vault)
        .ok_or_else(|| err("locked"))
}

/// The full session, `locked` when there is none and `password_required` for a vault-only one.
fn session_full(session: &Option<Session>) -> Result<&Unlocked> {
    match session {
        Some(Session::Full(u)) => Ok(u),
        Some(Session::VaultOnly(_)) => Err(err(PASSWORD_REQUIRED)),
        None => Err(err("locked")),
    }
}

/// The error code of every operation that needs the password-derived keys in a vault-only
/// (biometric) session. Not secret: the app answers it by asking for the master password once.
pub const PASSWORD_REQUIRED: &str = "password_required";

/// What [`Core::seal_biometric`] returns: the wrap to keep in the local cache and the new
/// biometric unlock key for the platform to put in its biometry-gated store. No `Debug`.
pub struct BiometricSeal {
    /// Container kind 0x08 (ciphertext; never uploaded).
    pub wrap: Vec<u8>,
    /// The fresh 32-byte unlock key; the platform stores it and wipes its copy.
    pub unlock_key: Zeroizing<Vec<u8>>,
}

/// The vault core: all secret state for one account on this device. No `Debug` (O-2).
pub struct Core {
    account: Option<AccountState>,
    secret_key: Option<AccountSecretKey>,
    session: Option<Session>,
    recovery_vault: Option<VaultKey>,
    sync: SyncState,
    device_id: String,
    pending: Option<PendingChange>,
    rotation: Option<RotationSnapshot>,
    /// Set for a vault without a server ("this device only", ADR 0027 §7).
    local: Option<LocalVault>,
}

/// What a vault without a server keeps besides the account state. Ciphertext only.
struct LocalVault {
    /// The recovery envelope, which a server would otherwise hold.
    recovery_env: B64,
}

/// The error of every operation that needs a server, on a vault that has none.
const NO_SERVER: &str = "invalid: this vault has no server";

impl Core {
    /// `device_id` is this device's base64url id (stored by the app).
    pub fn new(device_id: &str) -> Core {
        Core {
            account: None,
            secret_key: None,
            session: None,
            recovery_vault: None,
            sync: SyncState::default(),
            device_id: device_id.to_owned(),
            pending: None,
            rotation: None,
            local: None,
        }
    }

    // ---------------------------------------------------------------- state

    /// Sets the cached public account state (from `GET /v1/account`).
    pub fn set_account(&mut self, account_json: &str) -> Result<()> {
        self.account = Some(from_json(account_json)?);
        Ok(())
    }

    /// Loads persisted sync state (JSON) — ciphertext and public data only.
    pub fn load_sync(&mut self, json: &str) -> Result<()> {
        self.sync = if json.is_empty() {
            SyncState::default()
        } else {
            from_json(json)?
        };
        Ok(())
    }

    // ---------------------------------------------------------------- this device only (ADR 0027 §7)

    /// Marks this vault as "this device only" and sets its recovery envelope (base64url). From
    /// then on every edit is settled at once, and nothing can be exchanged with a server.
    pub fn set_local(&mut self, recovery_env: &str) -> Result<()> {
        self.local = Some(LocalVault {
            recovery_env: B64(bytes(recovery_env)?),
        });
        Ok(())
    }

    /// Settles pending edits of a device-only vault; does nothing for a vault on a server.
    fn settle(&mut self) -> Result<()> {
        if self.local.is_some() {
            let vault = session_vault(&self.session)?;
            sync_core::settle_local(&mut self.sync, vault).map_err(verr)?;
        }
        Ok(())
    }

    fn needs_server(&self) -> Result<()> {
        match self.local {
            Some(_) => Err(err(NO_SERVER)),
            None => Ok(()),
        }
    }

    /// Creates a vault that lives on this device only: the same keys and Emergency Kit as
    /// [`Core::create_account`], no email and nothing to send. Returns
    /// `{account, recovery_env, account_id, secret_key, secret_key_text, recovery_key_text}`.
    pub fn create_local_vault(
        &mut self,
        password: String,
        device_json: &str,
        fast_kdf: bool,
    ) -> Result<String> {
        let new = new_account("", password, device_json, fast_kdf)?;
        let p = &new.payload;
        let state = AccountState {
            account_id: p.account_id.clone(),
            email: String::new(),
            kdf_salt: p.kdf_salt.clone(),
            kdf_params: p.kdf_params.clone(),
            auth_pk: p.auth_pk.clone(),
            rauth_pk: p.rauth_pk.clone(),
            unlock_env: p.unlock_env.clone(),
            vmk_id: p.vmk_id.clone(),
            keyset_version: 1,
            vault_seq: 0,
            min_client_version: "0.0.0".to_owned(),
        };
        let out = json!({
            "account": state,
            "recovery_env": p.recovery_env,
            "account_id": p.account_id,
            "secret_key": b64::encode(new.secret_key.expose_secret()),
            "secret_key_text": encoding::format_account_secret_key(&new.secret_key).as_str(),
            "recovery_key_text": encoding::format_recovery_key(&new.recovery_key).as_str(),
        });
        let out = to_json(&out)?;
        self.local = Some(LocalVault {
            recovery_env: new.payload.recovery_env,
        });
        self.account = Some(state);
        self.sync = SyncState::default();
        self.secret_key = Some(new.secret_key);
        self.session = Some(Session::Full(Unlocked {
            vault: new.vault,
            auth: new.auth,
        }));
        Ok(out)
    }

    /// Opens a device-only vault's own recovery envelope with the Recovery Key. Next:
    /// `prepare_recovery_setup`, [`Core::local_change`], `commit_change`.
    pub fn open_local_recovery(&mut self, recovery_key_text: String) -> Result<()> {
        let recovery_key_text = Zeroizing::new(recovery_key_text);
        let local = self
            .local
            .as_ref()
            .ok_or_else(|| err("invalid: this vault is on a server"))?;
        let account = self
            .account
            .as_ref()
            .ok_or_else(|| err("invalid: no account"))?;
        let rk = encoding::parse_recovery_key(&recovery_key_text)
            .map_err(|_| err("invalid: recovery key"))?;
        let vault = account::open_recovery(
            self.account_id()?,
            VmkId::from_slice(&account.vmk_id.0).map_err(|_| err("invalid: vmk id"))?,
            &local.recovery_env.0,
            &rk,
        )
        .map_err(verr)?;
        self.recovery_vault = Some(vault);
        Ok(())
    }

    /// The state a prepared key change leads to, `{account, recovery_env}`, for a device-only
    /// vault. Changes nothing: the app stores it first, then calls `commit_change` with it.
    pub fn local_change(&self) -> Result<String> {
        let local = self
            .local
            .as_ref()
            .ok_or_else(|| err("invalid: this vault is on a server"))?;
        let mut state = self
            .account
            .clone()
            .ok_or_else(|| err("invalid: no account"))?;
        let recovery_env = match &self.pending {
            Some(PendingChange::Unlock(c)) => {
                state.kdf_salt = c.payload.kdf_salt.clone();
                state.kdf_params = c.payload.kdf_params.clone();
                state.auth_pk = c.payload.auth_pk.clone();
                state.unlock_env = c.payload.unlock_env.clone();
                &local.recovery_env
            }
            Some(PendingChange::Recovery(p)) => {
                state.rauth_pk = p.rauth_pk.clone();
                &p.recovery_env
            }
            Some(PendingChange::Recover(s)) => {
                state.kdf_salt = s.payload.kdf_salt.clone();
                state.kdf_params = s.payload.kdf_params.clone();
                state.auth_pk = s.payload.auth_pk.clone();
                state.unlock_env = s.payload.unlock_env.clone();
                state.rauth_pk = s.payload.rauth_pk.clone();
                &s.payload.recovery_env
            }
            Some(PendingChange::Rekey(_)) | None => {
                return Err(err("invalid: nothing to commit"));
            }
        };
        state.keyset_version += 1;
        to_json(&json!({ "account": state, "recovery_env": recovery_env }))
    }

    /// Exports sync state for IndexedDB.
    pub fn export_sync(&self) -> Result<String> {
        to_json(&self.sync)
    }

    pub fn is_unlocked(&self) -> bool {
        self.session.is_some()
    }

    /// True when the session came from the master password (and Secret Key): step-up operations,
    /// export and the Emergency Kit are available. False when locked or unlocked by biometrics.
    pub fn has_password_session(&self) -> bool {
        matches!(self.session, Some(Session::Full(_)))
    }

    /// Wipes every key from memory (R-ACC-5).
    pub fn lock(&mut self) {
        self.session = None;
        self.secret_key = None;
        self.recovery_vault = None;
        self.pending = None;
        self.rotation = None;
    }

    fn vault(&self) -> Result<&VaultKey> {
        session_vault(&self.session)
    }

    fn account_id(&self) -> Result<AccountId> {
        let a = self
            .account
            .as_ref()
            .ok_or_else(|| err("invalid: no account"))?;
        AccountId::from_slice(&a.account_id.0).map_err(|_| err("invalid: account id"))
    }

    // ---------------------------------------------------------------- local Secret Key wrap

    /// Header (21 bytes) and AAD for wrapping the Secret Key with WebCrypto AES-GCM (crypto §8.1).
    pub fn local_wrap_context(&self, account_id: &str) -> Result<String> {
        let ctx = Context::LocalSecretKeyWrap {
            account_id: AccountId::from_slice(&bytes(account_id)?)
                .map_err(|_| err("invalid: account id"))?,
            device_id: DeviceId::from_slice(&bytes(&self.device_id)?)
                .map_err(|_| err("invalid: device id"))?,
        };
        to_json(&json!({ "header": b64::encode(&ctx.header()), "aad": b64::encode(&ctx.aad()) }))
    }

    // ---------------------------------------------------------------- account creation and login

    /// Creates an account (crypto §7.1). Returns the request (JS adds `sig_device` by signing
    /// `message` with the device key) and the Emergency Kit secrets to show once.
    pub fn create_account(
        &mut self,
        email: &str,
        password: String,
        device_json: &str,
        fast_kdf: bool,
    ) -> Result<String> {
        self.needs_server()?;
        let NewAccount {
            payload,
            secret_key,
            recovery_key,
            vault,
            auth,
        } = new_account(email, password, device_json, fast_kdf)?;
        let payload_bytes = serde_json::to_vec(&payload).map_err(|_| err("invalid: payload"))?;
        let message = sign::create_message(&vault.account_id, &sign::sha256(&payload_bytes));
        let request = SignedRequest {
            payload: B64(payload_bytes),
            challenge_id: None,
            sig_account: B64(auth.sign(&message).to_vec()),
            sig_device: None,
            sig_new: None,
        };
        let out = json!({
            "request": request,
            "message": b64::encode(&message),
            "account_id": b64::encode(vault.account_id.as_bytes()),
            "secret_key": b64::encode(secret_key.expose_secret()),
            "secret_key_text": encoding::format_account_secret_key(&secret_key).as_str(),
            "recovery_key_text": encoding::format_recovery_key(&recovery_key).as_str(),
        });
        self.secret_key = Some(secret_key);
        self.session = Some(Session::Full(Unlocked { vault, auth }));
        to_json(&out)
    }

    /// Prepares a login on this device (crypto §7.4). JS signs `message` with the device key.
    #[allow(clippy::too_many_arguments)]
    pub fn prepare_login(
        &mut self,
        prelogin_json: &str,
        password: String,
        secret_key_text: String,
        challenge_id: &str,
        nonce: &str,
        device_json: &str,
        origin: &str,
    ) -> Result<String> {
        let password_z = Zeroizing::new(password);
        let password: &str = &password_z;
        let secret_key_text_z = Zeroizing::new(secret_key_text);
        let secret_key_text: &str = &secret_key_text_z;
        let pre: PreloginResponse = from_json(prelogin_json)?;
        let secret_key = encoding::parse_account_secret_key(secret_key_text)
            .map_err(|_| err("invalid: secret key"))?;
        let account_id =
            AccountId::from_slice(&pre.account_id.0).map_err(|_| err("invalid: account id"))?;
        let salt = KdfSalt::from_slice(&pre.kdf_salt.0).map_err(|_| err("invalid: salt"))?;
        let params = KdfParams::decode(&pre.kdf_params.0)
            .map_err(|_| err("invalid: kdf params rejected"))?;
        let auth = account::derive_auth(&account_id, &salt, &params, password, &secret_key)
            .map_err(verr)?;
        let device: DeviceInfo = from_json(device_json)?;
        let device_id =
            DeviceId::from_slice(&device.device_id.0).map_err(|_| err("invalid: device id"))?;
        let device_pk: [u8; 32] = device.device_pk.array().map_err(verr)?;
        let nonce = arr32(nonce)?;
        let message = sign::login_message(&account_id, &nonce, &device_id, &device_pk, origin);
        let request = json!({
            "account_id": b64::encode(account_id.as_bytes()),
            "challenge_id": challenge_id,
            "device": device,
            "sig_account": b64::encode(&auth.sign(&message)),
        });
        let out = json!({ "request": request, "message": b64::encode(&message), "secret_key": b64::encode(secret_key.expose_secret()) });
        to_json(&out)
    }

    /// The refresh message for the device key to sign (crypto §7.9).
    pub fn refresh_message(account_id: &str, nonce: &str, device_id: &str) -> Result<Vec<u8>> {
        let a =
            AccountId::from_slice(&bytes(account_id)?).map_err(|_| err("invalid: account id"))?;
        let d = DeviceId::from_slice(&bytes(device_id)?).map_err(|_| err("invalid: device id"))?;
        Ok(sign::refresh_message(&a, &arr32(nonce)?, &d))
    }

    /// Unlocks with the master password and the Secret Key bytes (from the local wrap).
    pub fn unlock(&mut self, password: String, secret_key: Vec<u8>) -> Result<()> {
        let password_z = Zeroizing::new(password);
        let password: &str = &password_z;
        let secret_key_z = Zeroizing::new(secret_key);
        let secret_key: &[u8] = &secret_key_z;
        let account = self
            .account
            .as_ref()
            .ok_or_else(|| err("invalid: no account"))?;
        let material = account::material_from_wire(account).map_err(verr)?;
        let ask = AccountSecretKey::from_slice(secret_key).map_err(|_| err("decrypt"))?;
        let unlocked = account::unlock(&material, password, &ask).map_err(verr)?;
        self.session = Some(Session::Full(unlocked));
        self.secret_key = Some(ask);
        Ok(())
    }

    /// Unlock after another device rotated the vault key (sync.md §8.4) without losing unsynced
    /// edits: opens the **old** envelope to snapshot pending edits, then unlocks with the new
    /// account state. Next: pull every page, then `finish_rotation()`.
    pub fn unlock_with_rotation(
        &mut self,
        password: String,
        secret_key: Vec<u8>,
        old_account_json: &str,
        new_account_json: &str,
    ) -> Result<()> {
        let password_z = Zeroizing::new(password);
        let password: &str = &password_z;
        let secret_key_z = Zeroizing::new(secret_key);
        let secret_key: &[u8] = &secret_key_z;
        self.set_account(old_account_json)?;
        // `unlock` takes owned copies and wipes them; ours are wiped when this returns.
        self.unlock(password.to_owned(), secret_key.to_vec())?;
        self.begin_rotation()?;
        self.set_account(new_account_json)?;
        let rotation = self.rotation.take();
        let result = self.unlock(password.to_owned(), secret_key.to_vec());
        self.rotation = rotation;
        result
    }

    /// Parses a typed Secret Key into its bytes (for the local wrap).
    pub fn parse_secret_key(text: String) -> Result<Vec<u8>> {
        let text = Zeroizing::new(text);
        let k =
            encoding::parse_account_secret_key(&text).map_err(|_| err("invalid: secret key"))?;
        Ok(k.expose_secret().to_vec())
    }

    /// The Secret Key in Emergency Kit format (Settings › Security, recovery.md §1).
    pub fn secret_key_text(&self) -> Result<String> {
        session_full(&self.session)?;
        let k = self.secret_key.as_ref().ok_or_else(|| err("locked"))?;
        Ok(encoding::format_account_secret_key(k).to_string())
    }

    // ---------------------------------------------------------------- biometric unlock (crypto §8.4)

    /// Seals the vault key under a **new** biometric unlock key (ADR 0021, design C-1: every
    /// password unlock draws a new key). Only a password session may seal: `password_required`
    /// otherwise, `locked` when locked. `now_unix` and `boot_time_unix` come from the platform
    /// (the core has no clock); `not_after = now + 14 days`. Returns the wrap for the local cache
    /// and the key for the platform's biometry-gated store; neither the vault key nor any other
    /// key leaves the core.
    pub fn seal_biometric(&self, now_unix: u64, boot_time_unix: u64) -> Result<BiometricSeal> {
        let unlocked = session_full(&self.session)?;
        let material = self.unlock_material()?;
        let device_id = self.own_device_id()?;
        let buk = BiometricUnlockKey::generate().map_err(|e| verr(e.into()))?;
        let wrap = account::seal_biometric(
            &unlocked.vault,
            &material,
            device_id,
            &buk,
            now_unix,
            boot_time_unix,
        )
        .map_err(verr)?;
        Ok(BiometricSeal {
            wrap,
            unlock_key: Zeroizing::new(buk.expose_secret().to_vec()),
        })
    }

    /// Unlocks from a biometric wrap into a vault-only session: no auth key and no Secret Key
    /// (every step-up operation then returns `password_required`). `unlock_key` is the platform's
    /// biometric unlock key; our copy is wiped on every path. Uses only the cached account state
    /// and this core's device id. Every failure of the key, the wrap or its time and boot checks is
    /// the one code `decrypt`; the state is unchanged on failure. Refused (`invalid: …`) when the
    /// core is already unlocked.
    pub fn unlock_biometric(
        &mut self,
        unlock_key: Vec<u8>,
        wrap: Vec<u8>,
        now_unix: u64,
        boot_time_unix: u64,
    ) -> Result<()> {
        let unlock_key_z = Zeroizing::new(unlock_key);
        if self.session.is_some() {
            return Err(err("invalid: already unlocked"));
        }
        let buk = BiometricUnlockKey::from_slice(&unlock_key_z).map_err(|_| err("decrypt"))?;
        let material = self.unlock_material()?;
        let device_id = self.own_device_id()?;
        let vault =
            account::open_biometric(&material, device_id, &buk, &wrap, now_unix, boot_time_unix)
                .map_err(verr)?;
        self.session = Some(Session::VaultOnly(vault));
        self.secret_key = None;
        Ok(())
    }

    fn unlock_material(&self) -> Result<account::UnlockMaterial> {
        let account = self
            .account
            .as_ref()
            .ok_or_else(|| err("invalid: no account"))?;
        account::material_from_wire(account).map_err(verr)
    }

    fn own_device_id(&self) -> Result<DeviceId> {
        DeviceId::from_slice(&bytes(&self.device_id)?).map_err(|_| err("invalid: device id"))
    }

    // ---------------------------------------------------------------- sync

    /// Applies one page of `GET /v1/sync/changes`. Returns `{outcome, …report}`.
    pub fn apply_changes(&mut self, json_text: &str) -> Result<String> {
        self.needs_server()?;
        let resp: ChangesResponse = from_json(json_text)?;
        let vault = session_vault(&self.session)?;
        match sync_core::apply_changes(&mut self.sync, vault, &resp).map_err(verr)? {
            PullOutcome::Applied(r) => to_json(&json!({
                "outcome": "applied", "applied": r.applied, "quarantined": r.quarantined, "conflicts": r.conflicts,
                "deletes_overridden": r.deletes_overridden, "events": r.events, "done": r.done, "rollback": r.rollback,
                "cursor": self.sync.cursor,
            })),
            PullOutcome::KeysetChanged { .. } => to_json(&json!({ "outcome": "keyset_changed" })),
        }
    }

    pub fn cursor(&self) -> u64 {
        self.sync.cursor
    }

    /// Prepares the next push request, or an empty string if there is nothing to send.
    pub fn prepare_push(&mut self) -> Result<String> {
        if self.local.is_some() {
            return Ok(String::new()); // no server: edits are settled here, never handed out
        }
        match sync_core::prepare_push(&mut self.sync, sync_core::MAX_PUSH) {
            Some(req) => to_json(&req),
            None => Ok(String::new()),
        }
    }

    pub fn apply_push(&mut self, request_json: &str, response_json: &str) -> Result<String> {
        self.needs_server()?;
        let req: PushRequest = from_json(request_json)?;
        let resp: PushResponse = from_json(response_json)?;
        let vault = session_vault(&self.session)?;
        let r = sync_core::apply_push_results(&mut self.sync, vault, &req, &resp).map_err(verr)?;
        to_json(
            &json!({ "applied": r.applied, "conflicts": r.conflicts, "invalid": r.invalid, "keyset_changed": r.keyset_changed }),
        )
    }

    /// Does nothing for a device-only vault: its records are the only copy.
    pub fn begin_resync(&mut self) {
        if self.local.is_none() {
            sync_core::begin_resync(&mut self.sync);
        }
    }

    /// Starts handling a vault-key rotation made elsewhere: snapshot pending edits with the old
    /// key. Next: `set_account(new)`, `unlock(...)`, pull all pages, `finish_rotation()`.
    pub fn begin_rotation(&mut self) -> Result<()> {
        self.needs_server()?;
        let vault = session_vault(&self.session)?;
        self.rotation = Some(sync_core::begin_rotation(&mut self.sync, vault).map_err(verr)?);
        Ok(())
    }

    pub fn finish_rotation(&mut self) -> Result<()> {
        let snapshot = self
            .rotation
            .take()
            .ok_or_else(|| err("invalid: no rotation in progress"))?;
        let vault = session_vault(&self.session)?;
        sync_core::finish_rotation(&mut self.sync, vault, snapshot).map_err(verr)
    }

    /// Counts for the sync indicator.
    pub fn status(&self) -> Result<String> {
        to_json(&json!({
            "pending": self.sync.outbox.len(),
            "conflicts": self.sync.conflicts.len(),
            "quarantined": self.sync.quarantine.len(),
            "failed": self.sync.failed.len(),
            "rollback": self.sync.rollback_warning,
            "unread_events": self.sync.events.iter().filter(|e| !e.acknowledged).count(),
            "session": match self.session {
                None => "locked",
                Some(Session::Full(_)) => "full",
                Some(Session::VaultOnly(_)) => "vault_only",
            },
        }))
    }

    // ---------------------------------------------------------------- items

    /// Display list (no concealed values), without the vaults (`list_vaults`). `vault_id` is the id of the item's
    /// vault, or null for Personal; a vault that no longer exists counts as Personal (ADR 0031).
    pub fn list_items(&self) -> Result<String> {
        let vault = self.vault()?;
        let mut vaults = HashSet::new();
        let mut items = Vec::new();
        for (key, e) in sync_core::effective(&self.sync).map_err(verr)? {
            let Ok(opened) = record::open(vault, &e.record) else {
                continue;
            };
            let Some(item) = opened.item else { continue };
            if item.is_vault() {
                vaults.insert(key);
                continue;
            }
            let shown = summary(&key, &item, e.pending, e.conflict);
            items.push((shown, item.vault().map(str::to_owned)));
        }
        let out: Vec<Value> = items
            .into_iter()
            .map(|(mut shown, id)| {
                shown["vault_id"] = json!(id.filter(|id| vaults.contains(id)));
                shown
            })
            .collect();
        to_json(&out)
    }

    // ---------------------------------------------------------------- vaults (ADR 0031)

    /// The vaults the user made, `[{"id", "name"}]` by name. Personal is not in it: it has no record.
    pub fn list_vaults(&self) -> Result<String> {
        let mut out = self.vaults()?;
        out.sort_by_key(|(_, name)| name.to_lowercase());
        let out: Vec<Value> = out
            .into_iter()
            .map(|(id, name)| json!({ "id": id, "name": name }))
            .collect();
        to_json(&out)
    }

    fn vaults(&self) -> Result<Vec<(String, String)>> {
        let vault = self.vault()?;
        Ok(sync_core::effective(&self.sync)
            .map_err(verr)?
            .into_iter()
            .filter_map(|(key, e)| Some((key, record::open(vault, &e.record).ok()?.item?)))
            .filter(|(_, item)| item.is_vault())
            .map(|(key, item)| (key, item.title.clone()))
            .collect())
    }

    /// Creates (`id` empty) or renames a vault. Returns its id. A name may be used once, whatever its case.
    pub fn save_vault(&mut self, id: &str, name: &str, now: &str) -> Result<String> {
        let name = name.trim();
        let same = |other: &str| other.to_lowercase() == name.to_lowercase();
        if same("Personal") || self.vaults()?.iter().any(|(k, n)| k != id && same(n)) {
            return Err(err("invalid: a vault with this name already exists"));
        }
        let mut item = if id.is_empty() {
            Item::new(
                Content::Vault(VaultFields::default()),
                name,
                now,
                &self.device_id,
            )
        } else {
            self.load(id)?
        };
        if !item.is_vault() {
            return Err(err("invalid: not a vault"));
        }
        item.title = name.to_owned();
        self.write_item(id, item, now)
    }

    /// Deletes a vault. Its items stay: they are in Personal from then on.
    pub fn delete_vault(&mut self, id: &str) -> Result<()> {
        if !self.load(id)?.is_vault() {
            return Err(err("invalid: not a vault"));
        }
        self.delete_item(id)
    }

    /// Moves an item into a vault; an empty `vault_id` is Personal.
    pub fn move_item(&mut self, id: &str, vault_id: &str, now: &str) -> Result<()> {
        let mut item = self.load(id)?;
        if !item.is_editable() || item.is_vault() {
            return Err(err("read_only"));
        }
        if !vault_id.is_empty() && !self.load(vault_id)?.is_vault() {
            return Err(err("invalid: not a vault"));
        }
        item.set_vault((!vault_id.is_empty()).then_some(vault_id));
        self.write_item(id, item, now)?;
        Ok(())
    }

    /// The SSH keys the agent may serve: every SSH item whose agent switch is on and whose key the
    /// agent supports (ADR 0008). Items that cannot be loaded are skipped. A key without a comment
    /// gets its item's title as one. The keys wipe themselves
    /// when dropped; the platform layer hands them straight to an agent and never to its UI.
    pub fn agent_keys(&self) -> Result<Vec<ssh::AgentKey>> {
        let vault = self.vault()?;
        let mut out = Vec::new();
        for (_, e) in sync_core::effective(&self.sync).map_err(verr)? {
            let Ok(opened) = record::open(vault, &e.record) else {
                continue;
            };
            let Some(item) = opened.item else { continue };
            if let Content::SshKey(k) = &item.content
                && k.agent.enabled
            {
                // The prompt and `ssh-add -l` show the comment; fall back to the item's title.
                let mut fields = k.clone();
                if fields.comment.trim().is_empty() {
                    fields.comment = item.title.clone();
                }
                if let Ok(key) = ssh::AgentKey::from_fields(&fields) {
                    out.push(key);
                }
            }
        }
        Ok(out)
    }

    // ---------------------------------------------------------------- AutoFill (ADR 0022)

    /// Logins matching the requested sites, best first (ADR 0022 "Matching").
    ///
    /// `services_json` is a list of what the system asks for, each either a string or
    /// `{"kind": "domain" | "url", "value": "..."}`. A login matches by the host of any of its
    /// URLs: the same host ranks `exact`, the same registrable domain `same_site`. Logins without a
    /// URL are never candidates. The result is
    /// `[{"id", "title", "username", "rank", "host"}]`, best rank first, then by title; it holds no
    /// concealed value. `locked` when the vault is locked.
    pub fn autofill_candidates(&self, services_json: &str) -> Result<String> {
        let vault = self.vault()?;
        let wanted = requested_hosts(services_json)?;
        let mut found: Vec<(Rank, String, String, String, String)> = Vec::new();
        for (key, e) in sync_core::effective(&self.sync).map_err(verr)? {
            let Ok(opened) = record::open(vault, &e.record) else {
                continue;
            };
            let Some(item) = opened.item else { continue };
            let Content::Login(l) = &item.content else {
                continue;
            };
            let best = login_hosts(l)
                .flat_map(|host| {
                    wanted
                        .iter()
                        .filter_map(|w| domain::match_rank(&host, w))
                        .max()
                        .map(|rank| (rank, host))
                })
                .max_by(|a, b| a.0.cmp(&b.0));
            if let Some((rank, host)) = best {
                found.push((rank, item.title.clone(), key, l.username.clone(), host));
            }
        }
        found.sort_by(|a, b| {
            b.0.cmp(&a.0)
                .then_with(|| a.1.to_lowercase().cmp(&b.1.to_lowercase()))
                .then_with(|| a.2.cmp(&b.2))
        });
        let out: Vec<Value> = found
            .into_iter()
            .map(|(rank, title, id, username, host)| {
                let rank = match rank {
                    Rank::Exact => "exact",
                    Rank::SameSite => "same_site",
                };
                json!({ "id": id, "title": title, "username": username, "rank": rank, "host": host })
            })
            .collect();
        to_json(&out)
    }

    /// What the app may give iOS for Quick fill (R-IOS-4, iOS design §6.7):
    /// `[{"id", "hosts", "username"}]` for logins that have a username and at least one URL host.
    /// No password, TOTP secret, title, notes or tags. `locked` when the vault is locked.
    pub fn credential_identities(&self) -> Result<String> {
        let vault = self.vault()?;
        let mut out: Vec<(String, Value)> = Vec::new();
        for (key, e) in sync_core::effective(&self.sync).map_err(verr)? {
            let Ok(opened) = record::open(vault, &e.record) else {
                continue;
            };
            let Some(item) = opened.item else { continue };
            let Content::Login(l) = &item.content else {
                continue;
            };
            let mut hosts: Vec<String> = Vec::new();
            for h in login_hosts(l) {
                if !hosts.contains(&h) {
                    hosts.push(h);
                }
            }
            if l.username.is_empty() || hosts.is_empty() {
                continue;
            }
            out.push((
                key.clone(),
                json!({ "id": key, "hosts": hosts, "username": l.username }),
            ));
        }
        out.sort_by(|a, b| a.0.cmp(&b.0));
        to_json(&out.into_iter().map(|(_, v)| v).collect::<Vec<_>>())
    }

    /// One item for display: concealed values replaced by `null` (use `reveal_field`).
    pub fn get_item(&self, id: &str) -> Result<String> {
        let item = self.load(id)?;
        let mut v: Value = serde_json::from_slice(&item.to_json().map_err(verr)?)
            .map_err(|_| err("invalid: item"))?;
        conceal(&mut v);
        v["id"] = Value::String(id.to_owned());
        v["editable"] = Value::Bool(item.is_editable());
        v["icon_png"] = item
            .icon_png()
            .map_or(Value::Null, |p| Value::String(p.to_owned()));
        to_json(&v)
    }

    /// One item with every value, for the edit form.
    pub fn get_item_for_edit(&self, id: &str) -> Result<String> {
        let item = self.load(id)?;
        if !item.is_editable() {
            return Err(err("read_only"));
        }
        String::from_utf8(item.to_json().map_err(verr)?).map_err(|_| err("invalid: item"))
    }

    /// Releases one concealed value: `password`, `totp_secret`, `private_key`, `notes`,
    /// `history:<n>` or `custom:<field id>`.
    pub fn reveal_field(&self, id: &str, field: &str) -> Result<String> {
        let item = self.load(id)?;
        let value = match (&item.content, field) {
            (Content::Login(l), "password") => l.password.clone(),
            (Content::Login(l), "totp_secret") => l
                .totp
                .as_ref()
                .map(|t| t.secret.clone())
                .unwrap_or_default(),
            (Content::Login(l), "username") => l.username.clone(),
            (Content::SshKey(k), "private_key") => k.private_key.clone(),
            (_, "notes") => item.notes.clone(),
            (_, f) if f.starts_with("history:") => {
                let n: usize = f[8..].parse().map_err(|_| err("invalid: field"))?;
                item.password_history
                    .get(n)
                    .map(|h| h.password.clone())
                    .ok_or_else(|| err("invalid: field"))?
            }
            (_, f) if f.starts_with("custom:") => item
                .custom_fields
                .iter()
                .find(|c| c.id == f[7..])
                .map(|c| c.value.clone())
                .ok_or_else(|| err("invalid: field"))?,
            _ => return Err(err("invalid: field")),
        };
        Ok(value)
    }

    fn load(&self, id: &str) -> Result<Item> {
        let vault = self.vault()?;
        let eff = sync_core::effective(&self.sync).map_err(verr)?;
        let e = eff.get(id).ok_or_else(|| err("invalid: unknown item"))?;
        record::open(vault, &e.record)
            .map_err(verr)?
            .item
            .ok_or_else(|| err("invalid: deleted"))
    }

    /// Creates (`id` empty) or updates an item from its JSON body. Returns the item id.
    pub fn save_item(&mut self, id: &str, item_json: &str, now: &str) -> Result<String> {
        let item = Item::from_json(item_json.as_bytes()).map_err(verr)?;
        self.write_item(id, item, now)
    }

    fn write_item(&mut self, id: &str, mut item: Item, now: &str) -> Result<String> {
        item.updated_at = now.to_owned();
        item.updated_by = self.device_id.clone();
        item.validate().map_err(verr)?;
        let vault = session_vault(&self.session)?;
        let out = if id.is_empty() {
            item.created_at = now.to_owned();
            sync_core::write(&mut self.sync, vault, Write::Create(&item)).map_err(verr)?
        } else {
            let item_id = ItemId::from_slice(&bytes(id)?).map_err(|_| err("invalid: id"))?;
            let eff = sync_core::effective(&self.sync).map_err(verr)?;
            if let Some(prev) = eff
                .get(id)
                .and_then(|e| record::open(vault, &e.record).ok())
                .and_then(|o| o.item)
            {
                item.created_at = prev.created_at.clone();
                item.record_password_change(&prev, now);
            }
            sync_core::write(&mut self.sync, vault, Write::Update(item_id, &item)).map_err(verr)?
        };
        self.settle()?;
        Ok(b64::encode(out.item_id.as_bytes()))
    }

    pub fn delete_item(&mut self, id: &str) -> Result<()> {
        let item_id = ItemId::from_slice(&bytes(id)?).map_err(|_| err("invalid: id"))?;
        let vault = session_vault(&self.session)?;
        sync_core::write(&mut self.sync, vault, Write::Delete(item_id)).map_err(verr)?;
        self.settle()
    }

    /// Restores a deleted item (undo): writes the previous content as a new revision.
    pub fn restore_item(&mut self, id: &str, item_json: &str, now: &str) -> Result<String> {
        self.save_item(id, item_json, now)
    }

    /// Encrypted export of this device's live items (ADR 0017): the account's own ciphertext,
    /// which opens with the current master password and Secret Key. Returns the file's JSON.
    pub fn export_vault(&self, now_ms: i64) -> Result<String> {
        session_full(&self.session)?;
        let vault = self.vault()?;
        let account = self
            .account
            .as_ref()
            .ok_or_else(|| err("invalid: no account"))?;
        let material = account::material_from_wire(account).map_err(verr)?;
        if material.vmk_id != vault.vmk_id {
            return Err(err(
                "invalid: the vault key is changing; sync and try again",
            ));
        }
        let records: Vec<_> = sync_core::effective(&self.sync)
            .map_err(verr)?
            .into_values()
            .map(|e| e.record)
            .collect();
        let file = export::build(&material, &records, now_ms).map_err(verr)?;
        to_json(&file)
    }

    /// Opens an export with the master password and Secret Key it was made with, and adds its
    /// items to this vault as new items. Returns how many were added.
    pub fn restore_export(
        &mut self,
        json_text: &str,
        password: String,
        secret_key_text: String,
        now: &str,
    ) -> Result<u32> {
        let password_z = Zeroizing::new(password);
        let password: &str = &password_z;
        let secret_key_text_z = Zeroizing::new(secret_key_text);
        let secret_key_text: &str = &secret_key_text_z;
        let file = export::parse(json_text.as_bytes()).map_err(verr)?;
        let ask = encoding::parse_account_secret_key(secret_key_text)
            .map_err(|_| err("invalid: secret key"))?;
        let items = export::open(&file, password, &ask).map_err(verr)?;
        let existing = self.vaults()?;
        let vault = session_vault(&self.session)?;
        let (sync, device_id) = (&mut self.sync, &self.device_id);
        let added = export::restore(&items, &existing, |item| {
            let mut item = item.clone();
            item.updated_at = now.to_owned();
            item.updated_by = device_id.clone();
            sync_core::write(sync, vault, Write::Create(&item))
                .map(|out| out.item_id)
                .map_err(verr)
        })?;
        self.settle()?;
        Ok(added as u32)
    }

    /// The current TOTP code of an item.
    pub fn totp(&self, id: &str, unix_seconds: u64) -> Result<String> {
        let item = self.load(id)?;
        let Content::Login(l) = &item.content else {
            return Err(err("invalid: not a login"));
        };
        let cfg = l.totp.as_ref().ok_or_else(|| err("invalid: no totp"))?;
        totp_json(cfg, unix_seconds)
    }

    /// Validates a TOTP configuration and returns a preview code (edit form).
    pub fn totp_preview(config_json: &str, unix_seconds: u64) -> Result<String> {
        let cfg: TotpConfig = from_json(config_json)?;
        totp_json(&cfg, unix_seconds)
    }

    /// Parses an `otpauth://totp/` link into a TOTP configuration.
    pub fn parse_otpauth(uri: &str) -> Result<String> {
        to_json(&totp::parse_otpauth_uri(uri).map_err(verr)?)
    }

    pub fn search(&self, query: &str) -> Result<String> {
        let vault = self.vault()?;
        let mut ids = Vec::new();
        for (key, e) in sync_core::effective(&self.sync).map_err(verr)? {
            if let Ok(o) = record::open(vault, &e.record)
                && let Some(item) = o.item
                && !item.is_vault()
                && search::matches(&item, query)
            {
                ids.push(key);
            }
        }
        to_json(&ids)
    }

    pub fn generate_password(options_json: &str) -> Result<String> {
        let o: Value = from_json(options_json)?;
        let opts = PasswordOptions {
            length: o["length"].as_u64().unwrap_or(20) as usize,
            digits: o["digits"].as_bool().unwrap_or(true),
            symbols: o["symbols"].as_bool().unwrap_or(true),
            avoid_lookalikes: o["avoid_lookalikes"].as_bool().unwrap_or(false),
        };
        let g = generator::password(&opts).map_err(verr)?;
        to_json(&json!({ "value": g.value.as_str(), "bits": g.bits }))
    }

    pub fn generate_passphrase(options_json: &str) -> Result<String> {
        let o: Value = from_json(options_json)?;
        let opts = PassphraseOptions {
            words: o["words"].as_u64().unwrap_or(6) as usize,
            separator: o["separator"].as_str().unwrap_or("-").to_owned(),
            capitalize: o["capitalize"].as_bool().unwrap_or(false),
        };
        let g = generator::passphrase(&opts).map_err(verr)?;
        to_json(&json!({ "value": g.value.as_str(), "bits": g.bits }))
    }

    /// Parses an OpenSSH private key into SSH item fields (R-SSH-1).
    pub fn import_ssh(pem: String, passphrase: String) -> Result<String> {
        let passphrase_z = Zeroizing::new(passphrase);
        let passphrase: &str = &passphrase_z;
        let pem_z = Zeroizing::new(pem);
        let pem: &str = &pem_z;
        let pass = (!passphrase.is_empty()).then_some(passphrase);
        to_json(&ssh::import_openssh(pem, pass).map_err(verr)?)
    }

    // ---------------------------------------------------------------- conflicts and events

    pub fn conflicts(&self) -> Result<String> {
        let out: Vec<Value> = self
            .sync
            .conflicts
            .iter()
            .map(|(id, c)| json!({ "id": id, "reason": c.reason }))
            .collect();
        to_json(&out)
    }

    /// Both versions of a conflict (concealed values withheld).
    pub fn open_conflict(&self, id: &str) -> Result<String> {
        let vault = self.vault()?;
        let (server, local) = sync_core::open_conflict(&self.sync, vault, id).map_err(verr)?;
        let show = |i: Option<Item>| -> Result<Value> {
            match i {
                Some(i) => {
                    let mut v: Value = serde_json::from_slice(&i.to_json().map_err(verr)?)
                        .map_err(|_| err("invalid: item"))?;
                    conceal(&mut v);
                    Ok(v)
                }
                None => Ok(Value::Null),
            }
        };
        to_json(
            &json!({ "server": show(server)?, "local": show(local)?, "reason": self.sync.conflicts.get(id).map(|c| c.reason) }),
        )
    }

    /// `choice`: `server`, `local` or `both`.
    pub fn resolve_conflict(&mut self, id: &str, choice: &str) -> Result<()> {
        let choice = match choice {
            "server" => Resolution::KeepServer,
            "local" => Resolution::KeepLocal,
            "both" => Resolution::KeepBoth,
            _ => return Err(err("invalid: choice")),
        };
        let vault = session_vault(&self.session)?;
        sync_core::resolve(&mut self.sync, vault, id, choice).map_err(verr)?;
        self.settle()
    }

    pub fn events(&self) -> Result<String> {
        to_json(&self.sync.events)
    }

    pub fn ack_event(&mut self, seq: u64) {
        for e in &mut self.sync.events {
            if e.seq == seq {
                e.acknowledged = true;
            }
        }
    }

    /// Accepts the server's data after a rollback warning, or on demand after a server restore
    /// (sync.md §7.1): forgets the highest sequence seen and starts a full resync. This device's
    /// own newer content is offered again once the pull is done. Next: run a normal sync.
    pub fn accept_server_rollback(&mut self) {
        if self.local.is_none() {
            sync_core::accept_server_rollback(&mut self.sync);
        }
    }

    // ---------------------------------------------------------------- step-up key changes

    /// Builds a step-up request (crypto §7.8) for `operation` with `payload_json`. When a pending
    /// unlock-key change exists, adds the new key's proof signature.
    pub fn stepup_request(
        &self,
        operation: &str,
        payload_json: &str,
        challenge_id: &str,
        nonce: &str,
    ) -> Result<String> {
        self.needs_server()?;
        let unlocked = session_full(&self.session)?;
        let payload: Value = from_json(payload_json)?;
        let new_auth = match &self.pending {
            Some(PendingChange::Unlock(c)) if operation == "change_unlock_keys" => {
                Some(&c.new_auth)
            }
            _ => None,
        };
        let req = account::stepup_request(
            &self.account_id()?,
            &bytes(challenge_id)?,
            &arr32(nonce)?,
            operation,
            &payload,
            &unlocked.auth,
            new_auth,
        )
        .map_err(verr)?;
        to_json(&req)
    }

    /// Prepares a master password change (R-ACC-6). Returns the payload JSON.
    pub fn prepare_password_change(&mut self, new_password: String) -> Result<String> {
        let new_password_z = Zeroizing::new(new_password);
        let new_password: &str = &new_password_z;
        session_full(&self.session)?;
        let vault = self.vault()?;
        let ask = self.secret_key.as_ref().ok_or_else(|| err("locked"))?;
        let change =
            account::change_password(vault, ask, new_password, KdfParams::DEFAULT).map_err(verr)?;
        let payload = to_json(&change.payload)?;
        self.pending = Some(PendingChange::Unlock(change));
        Ok(payload)
    }

    /// Prepares a Secret Key rotation (R-ACC-7). Returns `{payload, secret_key_text}`.
    pub fn prepare_secret_key_rotation(&mut self, password: String) -> Result<String> {
        let password_z = Zeroizing::new(password);
        let password: &str = &password_z;
        session_full(&self.session)?;
        let vault = self.vault()?;
        let change =
            account::rotate_secret_key(vault, password, KdfParams::DEFAULT).map_err(verr)?;
        let text = change
            .secret_key
            .as_ref()
            .map(|k| encoding::format_account_secret_key(k).to_string())
            .unwrap_or_default();
        let out = json!({ "payload": change.payload, "secret_key_text": text });
        self.pending = Some(PendingChange::Unlock(change));
        to_json(&out)
    }

    /// Prepares a Recovery Key replacement (R-REC-3). Returns `{payload, recovery_key_text}`.
    pub fn prepare_recovery_key(&mut self) -> Result<String> {
        session_full(&self.session)?;
        let change = account::replace_recovery_key(self.vault()?).map_err(verr)?;
        let out = json!({ "payload": change.payload, "recovery_key_text": encoding::format_recovery_key(&change.recovery_key).as_str() });
        self.pending = Some(PendingChange::Recovery(change.payload));
        to_json(&out)
    }

    /// Prepares a vault-key rotation (R-DEV-3) over every item this device has. Returns
    /// `{payload, recovery_key_text}`. Sync first so `expected_vault_seq` is current.
    pub fn prepare_rekey(&mut self, password: String, expected_vault_seq: u64) -> Result<String> {
        self.needs_server()?;
        let password_z = Zeroizing::new(password);
        let password: &str = &password_z;
        session_full(&self.session)?;
        let account = self
            .account
            .as_ref()
            .ok_or_else(|| err("invalid: no account"))?;
        let material = account::material_from_wire(account).map_err(verr)?;
        let ask = self.secret_key.as_ref().ok_or_else(|| err("locked"))?;
        if !self.sync.outbox.is_empty() || !self.sync.conflicts.is_empty() {
            return Err(err(
                "invalid: sync and resolve conflicts before changing the vault key",
            ));
        }
        let records = self
            .sync
            .records
            .values()
            .map(sync_core::record_from_wire)
            .collect::<std::result::Result<Vec<_>, _>>()
            .map_err(verr)?;
        let rotation = account::rotate_vmk(
            self.vault()?,
            &material,
            password,
            ask,
            &records,
            expected_vault_seq,
        )
        .map_err(verr)?;
        let out = json!({ "payload": rotation.payload, "recovery_key_text": encoding::format_recovery_key(&rotation.recovery_key).as_str() });
        self.pending = Some(PendingChange::Rekey(rotation));
        to_json(&out)
    }

    /// Call after the server accepted a prepared change, with the new account state. Returns the
    /// new Secret Key bytes (base64url) when it changed, so the app can re-wrap it locally.
    /// Returns the new Secret Key's bytes if this change created one (empty otherwise); the
    /// caller wraps them for local storage and then wipes them.
    pub fn commit_change(&mut self, account_json: &str) -> Result<Vec<u8>> {
        let state: AccountState = from_json(account_json)?;
        let local = self.local.is_some();
        let pending = self
            .pending
            .take()
            .ok_or_else(|| err("invalid: nothing to commit"))?;
        let mut new_secret = Vec::new();
        match pending {
            PendingChange::Unlock(c) => {
                if let Some(k) = c.secret_key {
                    new_secret = k.expose_secret().to_vec();
                    self.secret_key = Some(k);
                }
                if let Some(Session::Full(u)) = self.session.as_mut() {
                    u.auth = c.new_auth;
                }
            }
            PendingChange::Recovery(p) => {
                if let Some(l) = self.local.as_mut() {
                    l.recovery_env = p.recovery_env;
                }
            }
            PendingChange::Rekey(r) => {
                match self.session.as_mut() {
                    Some(Session::Full(u)) => u.vault = r.vault,
                    Some(Session::VaultOnly(v)) => *v = r.vault,
                    None => {}
                }
                // Every record changed key: pull everything again with the new key.
                sync_core::begin_resync(&mut self.sync);
            }
            PendingChange::Recover(s) => {
                new_secret = s.secret_key.expose_secret().to_vec();
                let vault = self
                    .recovery_vault
                    .take()
                    .ok_or_else(|| err("invalid: no recovery"))?;
                self.session = Some(Session::Full(Unlocked {
                    vault,
                    auth: s.auth,
                }));
                self.secret_key = Some(s.secret_key);
                if let Some(l) = self.local.as_mut() {
                    l.recovery_env = s.payload.recovery_env;
                }
                // Without a server the records are the only copy: nothing would bring them back.
                if !local {
                    sync_core::begin_resync(&mut self.sync);
                }
            }
        }
        self.account = Some(state);
        Ok(new_secret)
    }

    pub fn discard_change(&mut self) {
        self.pending = None;
    }

    // ---------------------------------------------------------------- recovery

    /// Login request for a device the server no longer knows (for example after the server was
    /// restored from an older backup; review N-2, sync.md §7.1). It is signed with the account
    /// auth key of the unlocked session, so neither the password nor the Secret Key is needed
    /// again. JS signs `message` with the device key, then posts `request` plus `sig_device` to
    /// `/v1/auth/login`. The device keeps its local data.
    pub fn prepare_relogin(
        &self,
        prelogin_json: &str,
        challenge_id: &str,
        nonce: &str,
        device_json: &str,
        origin: &str,
    ) -> Result<String> {
        let unlocked = session_full(&self.session)?;
        let pre: PreloginResponse = from_json(prelogin_json)?;
        let account_id =
            AccountId::from_slice(&pre.account_id.0).map_err(|_| err("invalid: account id"))?;
        // The server must not be able to make us sign a login for another account.
        if account_id != self.account_id()? {
            return Err(err("invalid: wrong account"));
        }
        let device: DeviceInfo = from_json(device_json)?;
        let device_id =
            DeviceId::from_slice(&device.device_id.0).map_err(|_| err("invalid: device id"))?;
        let device_pk: [u8; 32] = device.device_pk.array().map_err(verr)?;
        let nonce = arr32(nonce)?;
        let message = sign::login_message(&account_id, &nonce, &device_id, &device_pk, origin);
        let request = json!({
            "account_id": b64::encode(account_id.as_bytes()),
            "challenge_id": challenge_id,
            "device": device,
            "sig_account": b64::encode(&unlocked.auth.sign(&message)),
        });
        to_json(&json!({ "request": request, "message": b64::encode(&message) }))
    }

    /// Prepares the recovery login (crypto §7.7). JS signs `message` with the device key.
    pub fn prepare_recovery_login(
        &self,
        account_id: &str,
        challenge_id: &str,
        nonce: &str,
        recovery_key_text: String,
        device_json: &str,
        origin: &str,
    ) -> Result<String> {
        let recovery_key_text_z = Zeroizing::new(recovery_key_text);
        let recovery_key_text: &str = &recovery_key_text_z;
        let rk = encoding::parse_recovery_key(recovery_key_text)
            .map_err(|_| err("invalid: recovery key"))?;
        let account_id =
            AccountId::from_slice(&bytes(account_id)?).map_err(|_| err("invalid: account id"))?;
        let device: DeviceInfo = from_json(device_json)?;
        let device_pk: [u8; 32] = device.device_pk.array().map_err(verr)?;
        let nonce = arr32(nonce)?;
        let message = sign::recovery_message(&account_id, &nonce, &device_pk, origin);
        let rauth = account::recovery_auth(&account_id, &rk).map_err(verr)?;
        let request = json!({
            "account_id": b64::encode(account_id.as_bytes()),
            "challenge_id": challenge_id,
            "device": device,
            "sig_recovery": b64::encode(&rauth.sign(&message)),
        });
        to_json(&json!({ "request": request, "message": b64::encode(&message) }))
    }

    /// Opens the recovery envelope with the Recovery Key.
    pub fn open_recovery(
        &mut self,
        account_id: &str,
        vmk_id: &str,
        recovery_env: &str,
        recovery_key_text: String,
    ) -> Result<()> {
        let recovery_key_text_z = Zeroizing::new(recovery_key_text);
        let recovery_key_text: &str = &recovery_key_text_z;
        let rk: RecoveryKey = encoding::parse_recovery_key(recovery_key_text)
            .map_err(|_| err("invalid: recovery key"))?;
        let vault = account::open_recovery(
            AccountId::from_slice(&bytes(account_id)?).map_err(|_| err("invalid: account id"))?,
            VmkId::from_slice(&bytes(vmk_id)?).map_err(|_| err("invalid: vmk id"))?,
            &bytes(recovery_env)?,
            &rk,
        )
        .map_err(verr)?;
        self.recovery_vault = Some(vault);
        Ok(())
    }

    /// New credentials after recovery (R-REC-2). Returns `{payload, secret_key_text, recovery_key_text}`.
    pub fn prepare_recovery_setup(&mut self, new_password: String) -> Result<String> {
        let new_password_z = Zeroizing::new(new_password);
        let new_password: &str = &new_password_z;
        let vault = self
            .recovery_vault
            .as_ref()
            .ok_or_else(|| err("invalid: no recovery"))?;
        let setup =
            account::setup_after_recovery(vault, new_password, KdfParams::DEFAULT).map_err(verr)?;
        let out = json!({
            "payload": setup.payload,
            "secret_key_text": encoding::format_account_secret_key(&setup.secret_key).as_str(),
            "recovery_key_text": encoding::format_recovery_key(&setup.recovery_key).as_str(),
        });
        self.pending = Some(PendingChange::Recover(setup));
        to_json(&out)
    }
}

/// Makes the keys of a new account (crypto §7.1), for a server or for this device only.
fn new_account(
    email: &str,
    password: String,
    device_json: &str,
    fast_kdf: bool,
) -> Result<NewAccount> {
    let password = Zeroizing::new(password);
    let device: DeviceInfo = from_json(device_json)?;
    let params = if fast_kdf {
        KdfParams::new(KdfParams::MIN_M_KIB, KdfParams::MIN_T, 1)
            .map_err(|_| err("invalid: params"))?
    } else {
        KdfParams::DEFAULT
    };
    account::create_account(email, &password, &device, params).map_err(verr)
}

// Secret-holding types: fail the build if one gains `Debug` (O-2).
sync_core::vault_core::crypto_core::assert_not_debug!(Core, PendingChange, Session, BiometricSeal);

fn totp_json(cfg: &TotpConfig, unix_seconds: u64) -> Result<String> {
    let t = Totp::from_config(cfg).map_err(verr)?;
    let c = t.code_at(unix_seconds);
    to_json(
        &json!({ "code": c.code, "seconds_remaining": c.seconds_remaining, "period": c.period }),
    )
}

/// Replaces concealed values by `null` and adds `has_*` flags (design-principles §3.4).
fn conceal(v: &mut Value) {
    if let Some(f) = v.get_mut("fields") {
        for key in ["password", "private_key"] {
            if let Some(x) = f.get_mut(key) {
                let has = x.as_str().is_some_and(|s| !s.is_empty());
                *x = Value::Null;
                f[format!("has_{key}")] = Value::Bool(has);
            }
        }
        if let Some(t) = f.get_mut("totp")
            && t.is_object()
        {
            t["secret"] = Value::Null;
        }
    }
    if let Some(Value::Array(cs)) = v.get_mut("custom_fields") {
        for c in cs {
            if c["kind"] == "concealed" {
                c["value"] = Value::Null;
            }
        }
    }
    if let Some(Value::Array(hs)) = v.get_mut("password_history") {
        for h in hs {
            h["password"] = Value::Null;
        }
    }
}

fn summary(id: &str, item: &Item, pending: bool, conflict: bool) -> Value {
    let (subtitle, has_totp, host) = match &item.content {
        Content::Login(l) => {
            let host = l.urls.first().map(|u| host_of(&u.url)).unwrap_or_default();
            let sub = if l.username.is_empty() {
                host.clone()
            } else {
                l.username.clone()
            };
            (sub, l.totp.is_some(), host)
        }
        Content::Note(_) => (
            item.notes
                .lines()
                .next()
                .unwrap_or("")
                .chars()
                .take(60)
                .collect(),
            false,
            String::new(),
        ),
        Content::SshKey(k) => (
            format!(
                "{} · {}",
                k.key_type,
                k.fingerprint.chars().take(20).collect::<String>()
            ),
            false,
            String::new(),
        ),
        Content::Vault(_) => (String::new(), false, String::new()),
        Content::Unknown { .. } => ("Update urkey to view".into(), false, String::new()),
    };
    json!({
        "id": id, "type": item.content.kind(), "title": item.title, "subtitle": subtitle, "favorite": item.favorite,
        "tags": item.tags, "pending": pending, "conflict": conflict, "editable": item.is_editable(),
        "has_totp": has_totp, "host": host, "updated_at": item.updated_at,
        "icon_png": item.icon_png(),
    })
}

/// Hosts of a login's URLs, lower-cased; URLs without a host are skipped.
fn login_hosts(l: &sync_core::vault_core::item::LoginFields) -> impl Iterator<Item = String> + '_ {
    l.urls.iter().filter_map(|u| domain::host_of_url(&u.url))
}

/// The hosts named by an AutoFill request (`autofill_candidates`). At most 32 entries.
fn requested_hosts(services_json: &str) -> Result<Vec<String>> {
    let v: Value = from_json(services_json)?;
    let list = v.as_array().ok_or_else(|| err("invalid: services"))?;
    if list.len() > 32 {
        return Err(err("invalid: services"));
    }
    let mut out = Vec::new();
    for s in list {
        let value = match s {
            Value::String(t) => t.as_str(),
            Value::Object(o) => {
                if !matches!(
                    o.get("kind").and_then(Value::as_str),
                    None | Some("domain" | "url")
                ) {
                    return Err(err("invalid: services"));
                }
                o.get("value")
                    .and_then(Value::as_str)
                    .ok_or_else(|| err("invalid: services"))?
            }
            _ => return Err(err("invalid: services")),
        };
        if let Some(h) = domain::host_of_url(value) {
            out.push(h);
        }
    }
    Ok(out)
}

/// The host shown for a login: normalised (lower case, punycode, no userinfo, port or dot).
fn host_of(url: &str) -> String {
    domain::display_host(url)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_package_version() {
        assert_eq!(core_version(), env!("CARGO_PKG_VERSION"));
    }

    // ---------------------------------------------------------------- this device only

    const LOCAL_PW: &str = "test-only password";
    const STAMP: &str = "2026-12-25T10:00:00Z";

    /// A device-only vault with two items, and what the app would have stored for it.
    fn local_vault() -> (Core, Value) {
        let mut core = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        let made: Value = serde_json::from_str(
            &core
                .create_local_vault(LOCAL_PW.into(), DEVICE, true)
                .unwrap(),
        )
        .unwrap();
        for title in ["One", "Two"] {
            core.save_item("", &login(title, "u", &[]), STAMP).unwrap();
        }
        (core, made)
    }

    /// Opens it again as after a restart: from the stored state only.
    fn reopen(core: &Core, account: &Value, recovery_env: &Value) -> Core {
        let mut again = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        again.set_account(&account.to_string()).unwrap();
        again.load_sync(&core.export_sync().unwrap()).unwrap();
        again.set_local(recovery_env.as_str().unwrap()).unwrap();
        again
    }

    fn titles(core: &Core) -> Vec<String> {
        let list: Vec<Value> = serde_json::from_str(&core.list_items().unwrap()).unwrap();
        let mut t: Vec<String> = list
            .iter()
            .map(|i| i["title"].as_str().unwrap().to_owned())
            .collect();
        t.sort();
        t
    }

    fn secret_key_of(v: &Value) -> Vec<u8> {
        Core::parse_secret_key(v["secret_key_text"].as_str().unwrap().into()).unwrap()
    }

    #[test]
    fn a_local_vault_settles_every_edit_and_survives_a_restart() {
        let (mut core, made) = local_vault();
        assert_eq!(made["account"]["email"], "");
        let list: Vec<Value> = serde_json::from_str(&core.list_items().unwrap()).unwrap();
        assert!(list.iter().all(|i| i["pending"] == false));
        let id = list[0]["id"].as_str().unwrap().to_owned();
        for n in 0..3 {
            core.save_item(&id, &login(&format!("Edit {n}"), "u", &[]), STAMP)
                .unwrap();
        }
        core.delete_item(list[1]["id"].as_str().unwrap()).unwrap();
        let status: Value = serde_json::from_str(&core.status().unwrap()).unwrap();
        assert_eq!((&status["pending"], core.cursor()), (&json!(0), 6));

        let mut again = reopen(&core, &made["account"], &made["recovery_env"]);
        assert_eq!(
            again.unlock("wrong password".into(), secret_key_of(&made)),
            Err(err("decrypt"))
        );
        again.unlock(LOCAL_PW.into(), secret_key_of(&made)).unwrap();
        assert_eq!(titles(&again), ["Edit 2"]);
    }

    #[test]
    fn a_local_vault_exchanges_nothing_with_a_server() {
        let (mut core, _) = local_vault();
        let refused = Err(err(NO_SERVER));
        assert_eq!(core.prepare_push().unwrap(), "");
        assert_eq!(core.apply_changes("{}").map(|_| ()), refused);
        assert_eq!(core.apply_push("{}", "{}").map(|_| ()), refused);
        assert_eq!(core.begin_rotation(), refused);
        assert_eq!(core.stepup_request("x", "{}", "", "").map(|_| ()), refused);
        assert_eq!(core.prepare_rekey(LOCAL_PW.into(), 0).map(|_| ()), refused);
        // These would drop the records and wait for a server to send them again.
        core.begin_resync();
        core.accept_server_rollback();
        assert_eq!(titles(&core), ["One", "Two"]);
    }

    #[test]
    fn key_changes_of_a_local_vault_keep_the_items() {
        let (mut core, made) = local_vault();
        // Secret Key: the old one stops working with the new state, the new one opens it.
        let rotated: Value =
            serde_json::from_str(&core.prepare_secret_key_rotation(LOCAL_PW.into()).unwrap())
                .unwrap();
        let next: Value = serde_json::from_str(&core.local_change().unwrap()).unwrap();
        assert_eq!(next["recovery_env"], made["recovery_env"]);
        assert_eq!(next["account"]["keyset_version"], 2);
        assert_eq!(
            core.commit_change(&next["account"].to_string()).unwrap(),
            secret_key_of(&rotated)
        );
        let mut again = reopen(&core, &next["account"], &next["recovery_env"]);
        assert!(again.unlock(LOCAL_PW.into(), secret_key_of(&made)).is_err());
        again
            .unlock(LOCAL_PW.into(), secret_key_of(&rotated))
            .unwrap();
        assert_eq!(titles(&again), ["One", "Two"]);

        // Recovery Key: only the new one opens the new envelope.
        let new: Value = serde_json::from_str(&again.prepare_recovery_key().unwrap()).unwrap();
        let next: Value = serde_json::from_str(&again.local_change().unwrap()).unwrap();
        again.commit_change(&next["account"].to_string()).unwrap();
        let text = |v: &Value| v["recovery_key_text"].as_str().unwrap().to_owned();
        assert_eq!(again.open_local_recovery(text(&made)), Err(err("decrypt")));
        again.open_local_recovery(text(&new)).unwrap();
    }

    #[test]
    fn a_local_vault_is_recovered_with_all_its_items() {
        let (core, made) = local_vault();
        let mut lost = reopen(&core, &made["account"], &made["recovery_env"]);
        lost.open_local_recovery(made["recovery_key_text"].as_str().unwrap().into())
            .unwrap();
        let kit: Value = serde_json::from_str(
            &lost
                .prepare_recovery_setup("a new test password".into())
                .unwrap(),
        )
        .unwrap();
        let next: Value = serde_json::from_str(&lost.local_change().unwrap()).unwrap();
        lost.commit_change(&next["account"].to_string()).unwrap();
        assert_eq!(titles(&lost), ["One", "Two"]);

        let mut again = reopen(&lost, &next["account"], &next["recovery_env"]);
        assert!(again.unlock(LOCAL_PW.into(), secret_key_of(&made)).is_err());
        again
            .unlock("a new test password".into(), secret_key_of(&kit))
            .unwrap();
        assert_eq!(titles(&again), ["One", "Two"]);
        again
            .open_local_recovery(kit["recovery_key_text"].as_str().unwrap().into())
            .unwrap();
    }

    #[test]
    fn a_local_export_restores_into_another_local_vault() {
        let (core, made) = local_vault();
        let file = core.export_vault(0).unwrap();
        let mut other = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        other
            .create_local_vault("another test password".into(), DEVICE, true)
            .unwrap();
        let key = made["secret_key_text"].as_str().unwrap().to_owned();
        assert_eq!(
            other.restore_export(&file, LOCAL_PW.into(), key, STAMP),
            Ok(2)
        );
        assert_eq!(titles(&other), ["One", "Two"]);
        let status: Value = serde_json::from_str(&other.status().unwrap()).unwrap();
        assert_eq!(status["pending"], 0);
    }

    #[test]
    fn vaults_group_items() {
        let now = "2026-12-29T10:00:00Z";
        let mut core = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        core.create_account("t@example.test", "test-only password".into(), DEVICE, true)
            .unwrap();
        let list = |c: &Core| -> Vec<Value> { from_json(&c.list_items().unwrap()).unwrap() };
        let vaults = |c: &Core| -> Vec<Value> { from_json(&c.list_vaults().unwrap()).unwrap() };
        let item = core.save_item("", &login("Mail", "me", &[]), now).unwrap();
        assert!(list(&core)[0]["vault_id"].is_null(), "Personal");

        let work = core.save_vault("", " Work ", now).unwrap();
        let home = core.save_vault("", "home", now).unwrap();
        assert_eq!(
            vaults(&core),
            [
                json!({"id": home, "name": "home"}),
                json!({"id": work, "name": "Work"})
            ]
        );
        for taken in ["WORK", "personal"] {
            assert!(core.save_vault("", taken, now).is_err(), "{taken}");
        }
        core.save_vault(&work, "Office", now).unwrap();
        core.save_vault(&work, "OFFICE", now).unwrap(); // its own name in another case

        core.move_item(&item, &work, now).unwrap();
        assert_eq!(list(&core).len(), 1, "vaults are not items");
        assert_eq!(list(&core)[0]["vault_id"], json!(work));
        assert_eq!(core.reveal_field(&item, "password").unwrap(), "SECRET-PW");
        assert_eq!(core.search("office").unwrap(), "[]");
        assert!(core.move_item(&item, &item, now).is_err(), "not a vault");
        assert!(
            core.move_item(&work, &home, now).is_err(),
            "a vault is not moved"
        );
        assert!(core.save_vault(&item, "x", now).is_err());
        assert!(core.delete_vault(&item).is_err());

        core.delete_vault(&work).unwrap();
        assert_eq!(vaults(&core).len(), 1);
        assert_eq!(list(&core).len(), 1, "deleting a vault keeps its items");
        assert!(list(&core)[0]["vault_id"].is_null());
        core.move_item(&item, &home, now).unwrap();
        core.move_item(&item, "", now).unwrap();
        assert!(list(&core)[0]["vault_id"].is_null());
        core.lock();
        assert_eq!(core.list_vaults().map(|_| ()), Err(err("locked")));
    }

    #[test]
    fn locked_core_refuses_secrets() {
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        assert_eq!(core.list_items().map(|_| ()), Err(err("locked")));
        assert_eq!(core.secret_key_text().map(|_| ()), Err(err("locked")));
    }

    const DEVICE: &str = r#"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#;

    fn login(title: &str, user: &str, urls: &[&str]) -> String {
        let urls: Vec<Value> = urls
            .iter()
            .map(|u| json!({ "url": u, "label": "website" }))
            .collect();
        json!({ "schema": 1, "type": "login", "title": title, "notes": "SECRET-NOTE",
            "fields": { "username": user, "password": "SECRET-PW", "urls": urls,
                "totp": { "secret": "SECRET-TOTP" } } })
        .to_string()
    }

    fn autofill_core() -> (Core, Vec<String>) {
        let mut core = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        core.create_account("t@example.test", "test-only password".into(), DEVICE, true)
            .unwrap();
        let now = "2026-11-28T10:00:00Z";
        let mut ids = Vec::new();
        for item in [
            login("Sub", "sub-user", &["https://login.example.com/x"]),
            login("Exact", "exact-user", &["https://www.example.com:8443/a?b"]),
            login("Multi", "multi-user", &["https://other.test", "https://WWW.Example.com"]),
            login("Evil", "evil-user", &["https://evilexample.com", "https://example.com.evil.com"]),
            login("Nourl", "nourl-user", &[]),
            login("Pages", "pages-user", &["https://alice.github.io"]),
            json!({ "schema": 1, "type": "note", "title": "Note example.com", "notes": "SECRET-NOTE",
                "fields": {} })
            .to_string(),
        ] {
            ids.push(core.save_item("", &item, now).unwrap());
        }
        (core, ids)
    }

    #[test]
    fn item_icon_is_exposed_in_summary_and_detail_and_bad_icons_are_dropped() {
        let (mut core, _) = autofill_core();
        let now = "2026-11-28T10:00:00Z";
        let mut good: Value = serde_json::from_str(&login("Iconic", "u", &[])).unwrap();
        good["icon"] = json!({ "png": "iVBORw0KGgo=", "source": "custom" });
        let id = core.save_item("", &good.to_string(), now).unwrap();
        let mut bad: Value = serde_json::from_str(&login("Broken", "u", &[])).unwrap();
        bad["icon"] = json!({ "png": "AAAA", "source": "custom" });
        let bad_id = core.save_item("", &bad.to_string(), now).unwrap();
        let list: Vec<Value> = serde_json::from_str(&core.list_items().unwrap()).unwrap();
        let icon_of = |id: &str| list.iter().find(|v| v["id"] == id).unwrap()["icon_png"].clone();
        assert_eq!(icon_of(&id), "iVBORw0KGgo=");
        assert_eq!(icon_of(&bad_id), Value::Null);
        let detail: Value = serde_json::from_str(&core.get_item(&id).unwrap()).unwrap();
        assert_eq!(detail["icon_png"], "iVBORw0KGgo=");
        let edit: Value = serde_json::from_str(&core.get_item_for_edit(&bad_id).unwrap()).unwrap();
        assert!(edit.get("icon").is_none());
    }

    #[test]
    fn autofill_candidates_rank_and_exclude() {
        let (core, ids) = autofill_core();
        let out = core
            .autofill_candidates(r#"[{"kind":"domain","value":"www.example.com"}]"#)
            .unwrap();
        let v: Value = serde_json::from_str(&out).unwrap();
        let titles: Vec<&str> = v
            .as_array()
            .unwrap()
            .iter()
            .map(|c| c["title"].as_str().unwrap())
            .collect();
        // Exact first (by title), then same site; look-alikes, no-URL logins and notes never.
        assert_eq!(titles, ["Exact", "Multi", "Sub"]);
        assert_eq!(v[0]["rank"], "exact");
        assert_eq!(v[1]["rank"], "exact");
        assert_eq!(v[1]["host"], "www.example.com");
        assert_eq!(v[2]["rank"], "same_site");
        assert_eq!(v[2]["host"], "login.example.com");
        assert_eq!(v[0]["username"], "exact-user");
        assert_eq!(v[0]["id"], ids[1]);
        for secret in [
            "SECRET-PW",
            "SECRET-TOTP",
            "SECRET-NOTE",
            "password",
            "totp",
            "notes",
        ] {
            assert!(!out.contains(secret), "{secret} leaked");
        }
        // Urls and bare hosts, strings and objects; userinfo cannot redirect the match.
        let by_url = core
            .autofill_candidates(r#"["https://evil.test@login.example.com/","x.test"]"#)
            .unwrap();
        assert!(by_url.contains("\"Sub\"") && by_url.contains("\"exact\""));
        let phish = core
            .autofill_candidates(r#"["https://example.com@evil.test/"]"#)
            .unwrap();
        assert_eq!(phish, "[]");
        // Public suffix: another github.io site does not match.
        assert_eq!(
            core.autofill_candidates(r#"["bob.github.io"]"#).unwrap(),
            "[]"
        );
        assert!(
            core.autofill_candidates(r#"["alice.github.io"]"#)
                .unwrap()
                .contains("Pages")
        );
        assert_eq!(core.autofill_candidates("[]").unwrap(), "[]");
        for bad in ["{}", "[1]", r#"[{"kind":"app","value":"x"}]"#, "nope"] {
            assert!(
                core.autofill_candidates(bad)
                    .unwrap_err()
                    .code()
                    .starts_with("invalid")
            );
        }
    }

    #[test]
    fn credential_identities_hold_only_service_and_username() {
        let (core, ids) = autofill_core();
        let out = core.credential_identities().unwrap();
        let v: Value = serde_json::from_str(&out).unwrap();
        let list = v.as_array().unwrap();
        // Logins with a username and a URL host only: no note, no Nourl.
        assert_eq!(list.len(), 5);
        assert!(list.iter().all(|e| e.as_object().unwrap().len() == 3));
        let multi = list.iter().find(|e| e["id"] == ids[2]).unwrap();
        assert_eq!(multi["username"], "multi-user");
        assert_eq!(multi["hosts"], json!(["other.test", "www.example.com"]));
        assert!(!out.contains(&ids[4]));
        for secret in [
            "SECRET-PW",
            "SECRET-TOTP",
            "SECRET-NOTE",
            "Multi",
            "title",
            "tags",
        ] {
            assert!(!out.contains(secret), "{secret} leaked");
        }
    }

    #[test]
    fn autofill_needs_unlock() {
        let (mut core, _) = autofill_core();
        core.lock();
        assert_eq!(core.autofill_candidates("[]").unwrap_err().code(), "locked");
        assert_eq!(core.credential_identities().unwrap_err().code(), "locked");
        let fresh = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        assert_eq!(
            fresh.autofill_candidates("[]").unwrap_err().code(),
            "locked"
        );
    }

    // ---------------------------------------------------------------- biometric unlock (crypto §8.4)

    const PASSWORD: &str = "test-only password";
    const NOW: u64 = 1_800_000_000;
    const BOOT: u64 = 1_790_000_000;
    const DAY: u64 = 86_400;

    /// A password-unlocked core with an account state, one item, and its Secret Key bytes.
    fn full_core() -> (Core, Vec<u8>, Value, String) {
        let mut core = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        let out: Value = serde_json::from_str(
            &core
                .create_account("t@example.test", PASSWORD.into(), DEVICE, true)
                .unwrap(),
        )
        .unwrap();
        let payload: Value = serde_json::from_slice(
            &b64::decode(out["request"]["payload"].as_str().unwrap()).unwrap(),
        )
        .unwrap();
        let mut state = payload.clone();
        state["keyset_version"] = json!(1);
        state["vault_seq"] = json!(0);
        state["min_client_version"] = json!("0.0.0");
        core.set_account(&state.to_string()).unwrap();
        let id = core
            .save_item(
                "",
                &login("Site", "me", &["https://example.com"]),
                "2026-11-28T10:00:00Z",
            )
            .unwrap();
        let sk = b64::decode(out["secret_key"].as_str().unwrap()).unwrap();
        (core, sk, state, id)
    }

    /// Seals a password session and returns a locked core plus the key and wrap.
    fn sealed() -> (Core, Vec<u8>, Vec<u8>, Vec<u8>, Value, String) {
        let (mut core, sk, state, id) = full_core();
        let seal = core.seal_biometric(NOW, BOOT).unwrap();
        core.lock();
        (
            core,
            sk,
            seal.unlock_key.to_vec(),
            seal.wrap.clone(),
            state,
            id,
        )
    }

    fn vault_only_core() -> (Core, Vec<u8>, String) {
        let (mut core, sk, buk, wrap, _, id) = sealed();
        core.unlock_biometric(buk, wrap, NOW + DAY, BOOT).unwrap();
        (core, sk, id)
    }

    #[test]
    fn biometric_round_trip_gives_a_vault_only_session() {
        let (mut core, _, buk, wrap, _, id) = sealed();
        assert!(!core.is_unlocked() && !core.has_password_session());
        core.unlock_biometric(buk, wrap, NOW + DAY, BOOT).unwrap();
        assert!(core.is_unlocked());
        assert!(!core.has_password_session());
        let status: Value = serde_json::from_str(&core.status().unwrap()).unwrap();
        assert_eq!(status["session"], "vault_only");
        // The vault is usable: list, reveal, edit, outbox.
        assert_eq!(core.list_items().unwrap().matches("Site").count(), 1);
        assert_eq!(core.reveal_field(&id, "password").unwrap(), "SECRET-PW");
        core.save_item(
            &id,
            &login("Site 2", "me", &["https://example.com"]),
            "2026-11-28T11:00:00Z",
        )
        .unwrap();
        assert!(!core.prepare_push().unwrap().is_empty());
    }

    #[test]
    fn biometric_wrap_boundaries_and_uniform_errors() {
        let (mut core, _, buk, wrap, state, _) = sealed();
        let codes = std::cell::RefCell::new(Vec::<String>::new());
        let try_open = |core: &mut Core, key: &[u8], wrap: &[u8], now: u64, boot: u64| {
            let r = core.unlock_biometric(key.to_vec(), wrap.to_vec(), now, boot);
            if let Err(e) = &r {
                codes.borrow_mut().push(e.code().to_owned());
                assert!(!core.is_unlocked(), "a failure leaves the core locked");
            }
            r.is_ok()
        };
        // Expiry: now = not_after is fine (checked on a copy of the state below), +1 is not.
        assert!(!try_open(&mut core, &buk, &wrap, NOW + 14 * DAY + 1, BOOT));
        assert!(!try_open(&mut core, &buk, &wrap, NOW + 14 * DAY + 2, BOOT));
        // Another boot, either direction.
        assert!(!try_open(&mut core, &buk, &wrap, NOW, BOOT + 1));
        assert!(!try_open(&mut core, &buk, &wrap, NOW, BOOT - 1));
        // Clock rolled back more than 1 h before the seal time.
        assert!(!try_open(&mut core, &buk, &wrap, NOW - 3601, BOOT));
        assert!(!try_open(&mut core, &buk, &wrap, 0, BOOT));
        // Wrong key, short key, empty key, tampered or truncated wrap.
        assert!(!try_open(&mut core, &[7u8; 32], &wrap, NOW, BOOT));
        assert!(!try_open(&mut core, &buk[..31], &wrap, NOW, BOOT));
        assert!(!try_open(&mut core, &[], &wrap, NOW, BOOT));
        let mut bad = wrap.clone();
        *bad.last_mut().unwrap() ^= 1;
        assert!(!try_open(&mut core, &buk, &bad, NOW, BOOT));
        assert!(!try_open(
            &mut core,
            &buk,
            &wrap[..wrap.len() - 1],
            NOW,
            BOOT
        ));
        assert!(!try_open(&mut core, &buk, &[], NOW, BOOT));
        // Stale account context: salt (password / Secret Key change) and vmk_id (rotation).
        for field in ["kdf_salt", "vmk_id"] {
            let mut other = state.clone();
            other[field] = json!(b64::encode(&[9u8; 16]));
            core.set_account(&other.to_string()).unwrap();
            assert!(!try_open(&mut core, &buk, &wrap, NOW, BOOT));
        }
        core.set_account(&state.to_string()).unwrap();
        // Another device cannot open this device's wrap.
        let mut elsewhere = Core::new("AAAAAAAAAAAAAAAAAAAAAQ");
        elsewhere.set_account(&state.to_string()).unwrap();
        assert!(!try_open(&mut elsewhere, &buk, &wrap, NOW, BOOT));
        // Another account cannot either.
        let (mut stranger, ..) = sealed();
        assert!(!try_open(&mut stranger, &buk, &wrap, NOW, BOOT));
        // The one error code for all of it: nothing says which input was wrong.
        let codes = codes.borrow();
        assert_eq!(codes.len(), 16);
        assert!(codes.iter().all(|c| c == "decrypt"), "{codes:?}");
        // And the boundaries themselves open: seal time, seal - 1 h, not_after.
        for now in [NOW - 3600, NOW, NOW + 14 * DAY] {
            assert!(try_open(&mut core, &buk, &wrap, now, BOOT), "{now}");
            core.lock();
        }
    }

    #[test]
    fn biometric_unlock_needs_an_account_and_a_locked_core() {
        let mut fresh = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        assert_eq!(
            fresh
                .unlock_biometric(vec![1; 32], vec![0; 80], NOW, BOOT)
                .unwrap_err()
                .code(),
            "invalid: no account"
        );
        let (mut core, _, buk, wrap, ..) = sealed();
        core.unlock_biometric(buk.clone(), wrap.clone(), NOW, BOOT)
            .unwrap();
        assert_eq!(
            core.unlock_biometric(buk, wrap, NOW, BOOT)
                .unwrap_err()
                .code(),
            "invalid: already unlocked"
        );
        assert!(!core.has_password_session());
    }

    #[test]
    fn sealing_needs_a_password_session_and_draws_a_new_key_each_time() {
        let locked = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        assert_eq!(
            locked.seal_biometric(NOW, BOOT).err().unwrap().code(),
            "locked"
        );
        let (vault_only, ..) = vault_only_core();
        assert_eq!(
            vault_only.seal_biometric(NOW, BOOT).err().unwrap().code(),
            PASSWORD_REQUIRED
        );
        let (full, ..) = full_core();
        let a = full.seal_biometric(NOW, BOOT).unwrap();
        let b = full.seal_biometric(NOW, BOOT).unwrap();
        assert_eq!(a.unlock_key.len(), 32);
        assert_ne!(*a.unlock_key, *b.unlock_key, "C-1: a new key every time");
        assert_ne!(a.wrap, b.wrap);
        // The old key does not open the new wrap.
        let (mut core, ..) = full_core();
        let first = core.seal_biometric(NOW, BOOT).unwrap();
        let second = core.seal_biometric(NOW, BOOT).unwrap();
        core.lock();
        assert_eq!(
            core.unlock_biometric(first.unlock_key.to_vec(), second.wrap.clone(), NOW, BOOT)
                .unwrap_err()
                .code(),
            "decrypt"
        );
        core.unlock_biometric(second.unlock_key.to_vec(), second.wrap, NOW, BOOT)
            .unwrap();
        // A time that overflows is refused, not wrapped.
        let (full, ..) = full_core();
        assert!(full.seal_biometric(u64::MAX, BOOT).is_err());
    }

    #[test]
    fn wrap_and_key_hold_no_plaintext_secret() {
        let (full, ..) = full_core();
        let seal = full.seal_biometric(NOW, BOOT).unwrap();
        // 21-byte header + 24-byte nonce + 48-byte plaintext + 16-byte tag.
        assert_eq!(seal.wrap.len(), 21 + 24 + 48 + 16);
        assert_eq!(&seal.wrap[..4], &[b'U', b'K', 1, 8]);
    }

    type GuardedCall = (&'static str, Box<dyn Fn(&mut Core) -> Result<()>>);

    /// Every operation that needs the password-derived keys (`auth_sk` or the Secret Key).
    /// Each must return `password_required` in a vault-only session.
    fn guarded_calls() -> Vec<GuardedCall> {
        vec![
            (
                "stepup_request",
                Box::new(|c| {
                    c.stepup_request("change_unlock_keys", "{}", "AAAA", &b64::encode(&[0u8; 32]))
                        .map(|_| ())
                }),
            ),
            (
                "prepare_password_change",
                Box::new(|c| c.prepare_password_change("new pw".into()).map(|_| ())),
            ),
            (
                "prepare_secret_key_rotation",
                Box::new(|c| c.prepare_secret_key_rotation(PASSWORD.into()).map(|_| ())),
            ),
            (
                "prepare_recovery_key",
                Box::new(|c| c.prepare_recovery_key().map(|_| ())),
            ),
            (
                "prepare_rekey",
                Box::new(|c| c.prepare_rekey(PASSWORD.into(), 0).map(|_| ())),
            ),
            ("export_vault", Box::new(|c| c.export_vault(0).map(|_| ()))),
            (
                "secret_key_text",
                Box::new(|c| c.secret_key_text().map(|_| ())),
            ),
            (
                "prepare_relogin",
                Box::new(|c| {
                    c.prepare_relogin(
                        "{}",
                        "AAAA",
                        &b64::encode(&[0u8; 32]),
                        DEVICE,
                        "https://x.test",
                    )
                    .map(|_| ())
                }),
            ),
            (
                "seal_biometric",
                Box::new(|c| c.seal_biometric(NOW, BOOT).map(|_| ())),
            ),
        ]
    }

    /// Public `Core` methods that are deliberately allowed in a vault-only session or need no
    /// session at all. Adding a public method without listing it in one of the two tables fails
    /// `every_public_method_is_classified`.
    const NOT_GUARDED: &[&str] = &[
        // Device-only vaults: these make, open or read envelopes; the key changes they finish were
        // prepared by guarded calls or by the Recovery Key.
        "set_local",
        "create_local_vault",
        "open_local_recovery",
        "local_change",
        // construction, state, lifecycle
        "new",
        "set_account",
        "load_sync",
        "export_sync",
        "is_unlocked",
        "has_password_session",
        "lock",
        "unlock",
        "unlock_biometric",
        "unlock_with_rotation",
        "cursor",
        "status",
        // vault key only: items, sync, conflicts
        "apply_changes",
        "prepare_push",
        "apply_push",
        "begin_resync",
        "begin_rotation",
        "finish_rotation",
        "list_items",
        "agent_keys",
        "autofill_candidates",
        "credential_identities",
        "get_item",
        "get_item_for_edit",
        "reveal_field",
        "save_item",
        "delete_item",
        "restore_item",
        "list_vaults",
        "save_vault",
        "delete_vault",
        "move_item",
        "totp",
        "search",
        "conflicts",
        "open_conflict",
        "resolve_conflict",
        "events",
        "ack_event",
        "accept_server_rollback",
        // take the credentials as arguments (the caller proved them just now)
        "restore_export",
        "commit_change",
        "discard_change",
        "prepare_login",
        "prepare_recovery_login",
        "open_recovery",
        "prepare_recovery_setup",
        "create_account",
        // no session involved
        "local_wrap_context",
        "refresh_message",
        "parse_secret_key",
        "totp_preview",
        "parse_otpauth",
        "generate_password",
        "generate_passphrase",
        "import_ssh",
    ];

    fn public_core_methods() -> Vec<String> {
        let src = include_str!("lib.rs");
        let body = &src[..src.find("#[cfg(test)]").unwrap()];
        let start = body.find("impl Core {").unwrap();
        body[start..]
            .lines()
            .filter_map(|l| l.strip_prefix("    pub fn "))
            .map(|l| l.split(['(', '<']).next().unwrap().to_owned())
            .collect()
    }

    #[test]
    fn every_public_method_is_classified() {
        let guarded: Vec<&str> = guarded_calls().iter().map(|(n, _)| *n).collect();
        for name in public_core_methods() {
            let g = guarded.contains(&name.as_str());
            let n = NOT_GUARDED.contains(&name.as_str());
            assert!(
                g ^ n,
                "`Core::{name}` must be in exactly one of guarded_calls() and NOT_GUARDED \
                 (does it need auth_sk or the Secret Key? then it returns password_required)"
            );
        }
        for n in guarded.iter().chain(NOT_GUARDED) {
            assert!(
                public_core_methods().iter().any(|m| m == n),
                "stale entry {n}"
            );
        }
    }

    #[test]
    fn vault_only_refuses_every_guarded_call_with_password_required() {
        let (mut core, ..) = vault_only_core();
        for (name, call) in guarded_calls() {
            assert_eq!(
                call(&mut core).unwrap_err().code(),
                PASSWORD_REQUIRED,
                "{name}"
            );
            // Nothing was prepared or changed by the refused call.
            assert!(core.pending.is_none(), "{name}");
            assert!(!core.has_password_session(), "{name}");
        }
    }

    #[test]
    fn guarded_calls_say_locked_when_locked_and_work_in_a_password_session() {
        let mut locked = Core::new("AAAAAAAAAAAAAAAAAAAAAA");
        for (name, call) in guarded_calls() {
            assert_eq!(call(&mut locked).unwrap_err().code(), "locked", "{name}");
        }
        let (mut full, ..) = full_core();
        for (name, call) in guarded_calls() {
            if let Err(e) = call(&mut full) {
                assert_ne!(e.code(), PASSWORD_REQUIRED, "{name}");
            }
        }
        assert!(full.secret_key_text().is_ok());
        assert!(full.export_vault(0).is_ok());
    }

    #[test]
    fn password_unlock_upgrades_a_vault_only_session() {
        let (mut core, sk, ..) = vault_only_core();
        assert_eq!(
            core.secret_key_text().unwrap_err().code(),
            PASSWORD_REQUIRED
        );
        assert_eq!(
            core.unlock("wrong".into(), sk.clone()).unwrap_err().code(),
            "decrypt"
        );
        assert!(
            !core.has_password_session(),
            "a failed upgrade changes nothing"
        );
        core.unlock(PASSWORD.into(), sk).unwrap();
        assert!(core.has_password_session());
        assert!(core.secret_key_text().is_ok());
        assert!(core.export_vault(0).is_ok());
        let status: Value = serde_json::from_str(&core.status().unwrap()).unwrap();
        assert_eq!(status["session"], "full");
    }

    #[test]
    fn lock_wipes_the_session_kind_and_the_secret_key() {
        let (mut core, ..) = vault_only_core();
        core.lock();
        assert!(!core.is_unlocked() && !core.has_password_session());
        assert_eq!(core.list_items().unwrap_err().code(), "locked");
        let status: Value = serde_json::from_str(&core.status().unwrap()).unwrap();
        assert_eq!(status["session"], "locked");
        let (mut full, ..) = full_core();
        full.lock();
        assert!(!full.has_password_session());
        assert_eq!(full.secret_key_text().unwrap_err().code(), "locked");
        assert_eq!(
            full.seal_biometric(NOW, BOOT).err().unwrap().code(),
            "locked"
        );
        // A biometric session never holds the Secret Key, even after an earlier password one.
        let (mut again, _, buk, wrap, ..) = sealed();
        again.unlock_biometric(buk, wrap, NOW, BOOT).unwrap();
        assert!(again.secret_key.is_none());
    }

    #[test]
    fn conceal_removes_secrets() {
        let mut v = json!({
            "fields": { "password": "p", "totp": { "secret": "S" }, "private_key": "" },
            "custom_fields": [{ "kind": "concealed", "value": "c" }, { "kind": "text", "value": "t" }],
            "password_history": [{ "password": "old" }]
        });
        conceal(&mut v);
        let s = v.to_string();
        for secret in ["\"p\"", "\"S\"", "\"c\"", "\"old\""] {
            assert!(!s.contains(secret), "{secret} leaked");
        }
        assert_eq!(v["fields"]["has_password"], true);
        assert_eq!(v["fields"]["has_private_key"], false);
        assert_eq!(v["custom_fields"][1]["value"], "t");
    }

    #[test]
    fn host_parsing() {
        assert_eq!(host_of("https://github.com/login?x=1"), "github.com");
        assert_eq!(host_of("example.org/path"), "example.org");
        assert_eq!(host_of("https://bank.com@evil.com:8443/"), "evil.com");
        assert_eq!(
            display_site("https://login.Example.co.uk:1/x"),
            "example.co.uk"
        );
        assert_eq!(display_site("127.0.0.1"), "");
        assert!(display_host("https://\u{430}pple.com").starts_with("xn--"));
    }
}
