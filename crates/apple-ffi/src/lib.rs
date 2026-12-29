//! Swift API for the Apple apps (ADR 0019, R-NAT-1/2): a thin UniFFI wrapper over
//! [`client_core::Core`], the same session the web app uses through `wasm-bindings`.
//!
//! Rules (same as the web binding, overview §5):
//! - Swift gets an opaque `Core` object. No function returns a VMK, DEK, KEK or the account
//!   auth key. Secrets only come out where the web API already releases them: one concealed field
//!   at a time (`reveal_field`), the Secret Key for the Emergency Kit / local storage
//!   (`secret_key_text`, `parse_secret_key`, `commit_change`, account creation output).
//! - Every secret input (passwords, Secret Key and Recovery Key texts, PEM keys, passphrases) is
//!   `Vec<u8>` (Swift `Data`), never a `String`, so Swift can overwrite its copy. Rust turns it
//!   into a `String` in place (no copy) and `client-core` wraps that in `Zeroizing`. The new Secret
//!   Key comes back from account creation and sign-in as bytes (`CreatedAccount`, `PreparedLogin`),
//!   not inside a JSON string.
//! - Errors carry only the non-secret code from `client-core`.
//!
//! No hand-written `unsafe` here; the UniFFI scaffolding generates the FFI glue.

use std::sync::{Arc, Mutex, MutexGuard};

use serde_json::Value;
use sync_core::vault_core::b64;
use zeroize::Zeroize;

uniffi::setup_scaffolding!();

mod agent;
pub use agent::{AgentHost, AgentKeyInfo, SshConfirmer, SshRequestInfo};

/// A short, non-secret error code: `locked`, `decrypt`, `read_only` or `invalid: …`.
#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum CoreError {
    #[error("{code}")]
    Failed { code: String },
}

impl From<client_core::CoreError> for CoreError {
    fn from(e: client_core::CoreError) -> Self {
        CoreError::Failed {
            code: e.code().to_owned(),
        }
    }
}

type Result<T> = std::result::Result<T, CoreError>;

fn failed(code: &str) -> CoreError {
    CoreError::Failed {
        code: code.to_owned(),
    }
}

/// Turns secret bytes from Swift into the `String` `client-core` expects, reusing the buffer.
/// `client-core` wraps it in `Zeroizing`; on invalid UTF-8 the bytes are wiped here.
fn secret(bytes: Vec<u8>) -> Result<String> {
    String::from_utf8(bytes).map_err(|e| {
        let mut b = e.into_bytes();
        b.zeroize();
        failed("invalid: utf8")
    })
}

/// A new account's request and the Emergency Kit secrets, shown once (crypto §7.1).
#[derive(uniffi::Record)]
pub struct CreatedAccount {
    /// The signed create request (JSON). Swift adds `sig_device` by signing `message`.
    pub request_json: String,
    /// The exact bytes the device key must sign.
    pub message: Vec<u8>,
    /// Base64url account id.
    pub account_id: String,
    /// The new Secret Key's bytes, for Keychain storage. Swift overwrites its copy afterwards.
    pub secret_key: Vec<u8>,
    pub secret_key_text: String,
    pub recovery_key_text: String,
}

/// A prepared login on this device (crypto §7.4).
#[derive(uniffi::Record)]
pub struct PreparedLogin {
    /// The login request (JSON); Swift adds `sig_device` by signing `message`.
    pub request_json: String,
    /// The exact bytes the device key must sign.
    pub message: Vec<u8>,
    /// The Secret Key's bytes (parsed from the text the user typed), for Keychain storage.
    pub secret_key: Vec<u8>,
}

/// What `Core::seal_biometric` returns (biometric unlock design §2.2/§2.3): the wrap for the local
/// cache and the **new** biometric unlock key, released exactly once for Swift to put into its
/// biometry-gated Keychain item and then overwrite. The only key material that ever leaves the
/// core, and only here (R-NAT-2 review note). No `Debug`.
#[derive(uniffi::Record)]
pub struct BiometricSeal {
    /// Container kind 0x08 (ciphertext; never uploaded).
    pub wrap: Vec<u8>,
    /// The 32-byte unlock key. Swift wipes its copy right after storing it.
    pub unlock_key: Vec<u8>,
}

/// What a device-only vault stores besides its items (ADR 0027 §7): public data and ciphertext.
#[derive(uniffi::Record)]
pub struct LocalVaultState {
    /// `AccountState` JSON, as for a vault on a server.
    pub account_json: String,
    /// The recovery envelope, base64url.
    pub recovery_env: String,
}

/// A new device-only vault. No `Debug`: it holds the Emergency Kit.
#[derive(uniffi::Record)]
pub struct CreatedLocalVault {
    pub state: LocalVaultState,
    pub account_id: String,
    /// Raw Secret Key for the Keychain; Swift overwrites its copy after storing it.
    pub secret_key: Vec<u8>,
    pub secret_key_text: String,
    pub recovery_key_text: String,
}

fn local_state(v: &Value) -> Result<LocalVaultState> {
    Ok(LocalVaultState {
        account_json: json_of(v, "account")?,
        recovery_env: text(v, "recovery_env")?,
    })
}

fn text(v: &Value, key: &str) -> Result<String> {
    v.get(key)
        .and_then(Value::as_str)
        .map(str::to_owned)
        .ok_or_else(|| failed("invalid: core output"))
}

fn bytes_of(v: &Value, key: &str) -> Result<Vec<u8>> {
    b64::decode(&text(v, key)?).map_err(|_| failed("invalid: core output"))
}

fn json_of(v: &Value, key: &str) -> Result<String> {
    v.get(key)
        .map(Value::to_string)
        .ok_or_else(|| failed("invalid: core output"))
}

/// Version of the urkey core in this library.
#[uniffi::export]
pub fn core_version() -> String {
    client_core::core_version()
}

/// The host of a URL or domain as shown in the AutoFill "Fill anyway?" prompt: lower case,
/// punycode, no userinfo, port or trailing dot; empty when there is none.
#[uniffi::export]
pub fn display_host(url_or_host: String) -> String {
    client_core::display_host(&url_or_host)
}

/// The registrable domain of a URL or domain, for the same prompt; empty when there is none.
#[uniffi::export]
pub fn display_site(url_or_host: String) -> String {
    client_core::display_site(&url_or_host)
}

/// The refresh message for the device key to sign (crypto §7.9).
#[uniffi::export]
pub fn refresh_message(account_id: String, nonce: String, device_id: String) -> Result<Vec<u8>> {
    Ok(client_core::Core::refresh_message(
        &account_id,
        &nonce,
        &device_id,
    )?)
}

/// Parses a typed Secret Key into its bytes (for local storage in the Keychain).
#[uniffi::export]
pub fn parse_secret_key(text: Vec<u8>) -> Result<Vec<u8>> {
    Ok(client_core::Core::parse_secret_key(secret(text)?)?)
}

/// Validates a TOTP configuration and returns a preview code (edit form).
#[uniffi::export]
pub fn totp_preview(config_json: String, unix_seconds: u64) -> Result<String> {
    Ok(client_core::Core::totp_preview(&config_json, unix_seconds)?)
}

/// Parses an `otpauth://totp/` link into a TOTP configuration.
#[uniffi::export]
pub fn parse_otpauth(uri: String) -> Result<String> {
    Ok(client_core::Core::parse_otpauth(&uri)?)
}

#[uniffi::export]
pub fn generate_password(options_json: String) -> Result<String> {
    Ok(client_core::Core::generate_password(&options_json)?)
}

#[uniffi::export]
pub fn generate_passphrase(options_json: String) -> Result<String> {
    Ok(client_core::Core::generate_passphrase(&options_json)?)
}

/// Parses an OpenSSH private key into SSH item fields (R-SSH-1).
#[uniffi::export]
pub fn import_ssh(pem: Vec<u8>, passphrase: Vec<u8>) -> Result<String> {
    Ok(client_core::Core::import_ssh(
        secret(pem)?,
        secret(passphrase)?,
    )?)
}

/// The vault core: all secret state for one account on this device. Swift must use one `Core`
/// from one actor (ADR 0020); the mutex only makes the object safe to share across threads.
#[derive(uniffi::Object)]
pub struct Core {
    inner: Mutex<client_core::Core>,
    /// The hosted SSH agent whose keys come from this `Core`; cleared on lock (ADR 0023).
    agent: Mutex<Option<Arc<ssh_agent::Agent>>>,
}

// Holds every key of the unlocked vault: fail the build if it gains `Debug` (O-2).
client_core::assert_not_debug!(
    Core,
    CreatedAccount,
    CreatedLocalVault,
    PreparedLogin,
    BiometricSeal
);

impl Core {
    fn core(&self) -> Result<MutexGuard<'_, client_core::Core>> {
        self.inner.lock().map_err(|_| CoreError::Failed {
            code: "invalid: core unavailable".to_owned(),
        })
    }
}

#[uniffi::export]
impl Core {
    /// `device_id` is this device's base64url id (stored by the app).
    #[uniffi::constructor]
    pub fn new(device_id: String) -> Arc<Self> {
        Arc::new(Core {
            inner: Mutex::new(client_core::Core::new(&device_id)),
            agent: Mutex::new(None),
        })
    }

    // ---------------------------------------------------------------- state

    pub fn set_account(&self, account_json: String) -> Result<()> {
        Ok(self.core()?.set_account(&account_json)?)
    }

    pub fn load_sync(&self, json: String) -> Result<()> {
        Ok(self.core()?.load_sync(&json)?)
    }

    pub fn export_sync(&self) -> Result<String> {
        Ok(self.core()?.export_sync()?)
    }

    pub fn is_unlocked(&self) -> bool {
        self.core().map(|c| c.is_unlocked()).unwrap_or(false)
    }

    /// Wipes every key from memory (R-ACC-5). Always succeeds from Swift's point of view.
    pub fn lock(&self) {
        if let Ok(slot) = self.agent.lock()
            && let Some(agent) = slot.as_ref()
        {
            agent.clear();
        }
        if let Ok(mut c) = self.core() {
            c.lock();
        }
    }

    // ---------------------------------------------------------------- account creation and login

    pub fn create_account(
        &self,
        email: String,
        password: Vec<u8>,
        device_json: String,
        fast_kdf: bool,
    ) -> Result<CreatedAccount> {
        let password = secret(password)?;
        let out = self
            .core()?
            .create_account(&email, password, &device_json, fast_kdf)?;
        let v: Value = serde_json::from_str(&out).map_err(|_| failed("invalid: core output"))?;
        Ok(CreatedAccount {
            request_json: json_of(&v, "request")?,
            message: bytes_of(&v, "message")?,
            account_id: text(&v, "account_id")?,
            secret_key: bytes_of(&v, "secret_key")?,
            secret_key_text: text(&v, "secret_key_text")?,
            recovery_key_text: text(&v, "recovery_key_text")?,
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub fn prepare_login(
        &self,
        prelogin_json: String,
        password: Vec<u8>,
        secret_key_text: Vec<u8>,
        challenge_id: String,
        nonce: String,
        device_json: String,
        origin: String,
    ) -> Result<PreparedLogin> {
        let (password, secret_key_text) = (secret(password)?, secret(secret_key_text)?);
        let out = self.core()?.prepare_login(
            &prelogin_json,
            password,
            secret_key_text,
            &challenge_id,
            &nonce,
            &device_json,
            &origin,
        )?;
        let v: Value = serde_json::from_str(&out).map_err(|_| failed("invalid: core output"))?;
        Ok(PreparedLogin {
            request_json: json_of(&v, "request")?,
            message: bytes_of(&v, "message")?,
            secret_key: bytes_of(&v, "secret_key")?,
        })
    }

    pub fn unlock(&self, password: Vec<u8>, secret_key: Vec<u8>) -> Result<()> {
        Ok(self.core()?.unlock(secret(password)?, secret_key)?)
    }

    pub fn unlock_with_rotation(
        &self,
        password: Vec<u8>,
        secret_key: Vec<u8>,
        old_account_json: String,
        new_account_json: String,
    ) -> Result<()> {
        Ok(self.core()?.unlock_with_rotation(
            secret(password)?,
            secret_key,
            &old_account_json,
            &new_account_json,
        )?)
    }

    pub fn secret_key_text(&self) -> Result<String> {
        Ok(self.core()?.secret_key_text()?)
    }

    // ---------------------------------------------------------------- biometric unlock (crypto §8.4)

    /// True for a password session; false when locked or unlocked by biometrics (vault only).
    pub fn has_password_session(&self) -> bool {
        self.core()
            .map(|c| c.has_password_session())
            .unwrap_or(false)
    }

    /// Seals the vault key under a new biometric unlock key. Only after a password unlock
    /// (`password_required` otherwise). `now_unix` and `boot_time_unix` are plain seconds from the
    /// platform. The returned key is released once: store it, then overwrite your copy.
    pub fn seal_biometric(&self, now_unix: u64, boot_time_unix: u64) -> Result<BiometricSeal> {
        let seal = self.core()?.seal_biometric(now_unix, boot_time_unix)?;
        let client_core::BiometricSeal {
            wrap,
            mut unlock_key,
        } = seal;
        // Moves the bytes out of the wiping wrapper into the record handed to Swift; the empty
        // wrapper left behind is wiped on drop.
        let unlock_key_bytes = std::mem::take(&mut *unlock_key);
        Ok(BiometricSeal {
            wrap,
            unlock_key: unlock_key_bytes,
        })
    }

    /// Unlocks from the wrap and the biometric unlock key into a vault-only session. Every failure
    /// of the key, the wrap or its time and boot checks is the one code `decrypt`. Our copy of the
    /// key is wiped on every path, including a failed length check.
    pub fn unlock_biometric(
        &self,
        unlock_key: Vec<u8>,
        wrap: Vec<u8>,
        now_unix: u64,
        boot_time_unix: u64,
    ) -> Result<()> {
        let mut unlock_key = unlock_key;
        match self.core() {
            Ok(mut core) => {
                Ok(core.unlock_biometric(unlock_key, wrap, now_unix, boot_time_unix)?)
            }
            Err(e) => {
                unlock_key.zeroize();
                Err(e)
            }
        }
    }

    // ---------------------------------------------------------------- sync

    pub fn apply_changes(&self, json_text: String) -> Result<String> {
        Ok(self.core()?.apply_changes(&json_text)?)
    }

    pub fn cursor(&self) -> Result<u64> {
        Ok(self.core()?.cursor())
    }

    pub fn prepare_push(&self) -> Result<String> {
        Ok(self.core()?.prepare_push()?)
    }

    pub fn apply_push(&self, request_json: String, response_json: String) -> Result<String> {
        Ok(self.core()?.apply_push(&request_json, &response_json)?)
    }

    pub fn begin_resync(&self) -> Result<()> {
        self.core()?.begin_resync();
        Ok(())
    }

    pub fn begin_rotation(&self) -> Result<()> {
        Ok(self.core()?.begin_rotation()?)
    }

    pub fn finish_rotation(&self) -> Result<()> {
        Ok(self.core()?.finish_rotation()?)
    }

    pub fn status(&self) -> Result<String> {
        Ok(self.core()?.status()?)
    }

    // ---------------------------------------------------------------- items

    pub fn list_items(&self) -> Result<String> {
        Ok(self.core()?.list_items()?)
    }

    pub fn get_item(&self, id: String) -> Result<String> {
        Ok(self.core()?.get_item(&id)?)
    }

    pub fn get_item_for_edit(&self, id: String) -> Result<String> {
        Ok(self.core()?.get_item_for_edit(&id)?)
    }

    /// Releases one concealed value (see `client_core::Core::reveal_field`).
    pub fn reveal_field(&self, id: String, field: String) -> Result<String> {
        Ok(self.core()?.reveal_field(&id, &field)?)
    }

    pub fn save_item(&self, id: String, item_json: String, now: String) -> Result<String> {
        Ok(self.core()?.save_item(&id, &item_json, &now)?)
    }

    pub fn delete_item(&self, id: String) -> Result<()> {
        Ok(self.core()?.delete_item(&id)?)
    }

    pub fn restore_item(&self, id: String, item_json: String, now: String) -> Result<String> {
        Ok(self.core()?.restore_item(&id, &item_json, &now)?)
    }

    pub fn list_vaults(&self) -> Result<String> {
        Ok(self.core()?.list_vaults()?)
    }

    pub fn save_vault(&self, id: String, name: String, now: String) -> Result<String> {
        Ok(self.core()?.save_vault(&id, &name, &now)?)
    }

    pub fn delete_vault(&self, id: String) -> Result<()> {
        Ok(self.core()?.delete_vault(&id)?)
    }

    pub fn move_item(&self, id: String, vault_id: String, now: String) -> Result<()> {
        Ok(self.core()?.move_item(&id, &vault_id, &now)?)
    }

    pub fn export_vault(&self, now_ms: i64) -> Result<String> {
        Ok(self.core()?.export_vault(now_ms)?)
    }

    pub fn restore_export(
        &self,
        json_text: String,
        password: Vec<u8>,
        secret_key_text: Vec<u8>,
        now: String,
    ) -> Result<u32> {
        let (password, secret_key_text) = (secret(password)?, secret(secret_key_text)?);
        Ok(self
            .core()?
            .restore_export(&json_text, password, secret_key_text, &now)?)
    }

    pub fn totp(&self, id: String, unix_seconds: u64) -> Result<String> {
        Ok(self.core()?.totp(&id, unix_seconds)?)
    }

    pub fn search(&self, query: String) -> Result<String> {
        Ok(self.core()?.search(&query)?)
    }

    // ---------------------------------------------------------------- AutoFill (ADR 0022)

    /// Ranked matching logins for the requested sites; never holds a concealed value.
    pub fn autofill_candidates(&self, services_json: String) -> Result<String> {
        Ok(self.core()?.autofill_candidates(&services_json)?)
    }

    /// Service and username of each login for Quick fill; nothing else.
    pub fn credential_identities(&self) -> Result<String> {
        Ok(self.core()?.credential_identities()?)
    }

    // ---------------------------------------------------------------- conflicts and events

    pub fn conflicts(&self) -> Result<String> {
        Ok(self.core()?.conflicts()?)
    }

    pub fn open_conflict(&self, id: String) -> Result<String> {
        Ok(self.core()?.open_conflict(&id)?)
    }

    pub fn resolve_conflict(&self, id: String, choice: String) -> Result<()> {
        Ok(self.core()?.resolve_conflict(&id, &choice)?)
    }

    pub fn events(&self) -> Result<String> {
        Ok(self.core()?.events()?)
    }

    pub fn ack_event(&self, seq: u64) -> Result<()> {
        self.core()?.ack_event(seq);
        Ok(())
    }

    pub fn accept_server_rollback(&self) -> Result<()> {
        self.core()?.accept_server_rollback();
        Ok(())
    }

    // ---------------------------------------------------------------- step-up key changes

    pub fn stepup_request(
        &self,
        operation: String,
        payload_json: String,
        challenge_id: String,
        nonce: String,
    ) -> Result<String> {
        Ok(self
            .core()?
            .stepup_request(&operation, &payload_json, &challenge_id, &nonce)?)
    }

    pub fn prepare_password_change(&self, new_password: Vec<u8>) -> Result<String> {
        Ok(self
            .core()?
            .prepare_password_change(secret(new_password)?)?)
    }

    pub fn prepare_secret_key_rotation(&self, password: Vec<u8>) -> Result<String> {
        Ok(self
            .core()?
            .prepare_secret_key_rotation(secret(password)?)?)
    }

    pub fn prepare_recovery_key(&self) -> Result<String> {
        Ok(self.core()?.prepare_recovery_key()?)
    }

    pub fn prepare_rekey(&self, password: Vec<u8>, expected_vault_seq: u64) -> Result<String> {
        Ok(self
            .core()?
            .prepare_rekey(secret(password)?, expected_vault_seq)?)
    }

    // ---------------------------------------------------------------- this device only (ADR 0027 §7)

    /// Marks this vault as "this device only" and sets its recovery envelope (base64url).
    pub fn set_local(&self, recovery_env: String) -> Result<()> {
        Ok(self.core()?.set_local(&recovery_env)?)
    }

    /// Creates a vault that lives on this device only. The core is unlocked afterwards.
    pub fn create_local_vault(
        &self,
        password: Vec<u8>,
        device_json: String,
        fast_kdf: bool,
    ) -> Result<CreatedLocalVault> {
        let password = secret(password)?;
        let out = self
            .core()?
            .create_local_vault(password, &device_json, fast_kdf)?;
        let v: Value = serde_json::from_str(&out).map_err(|_| failed("invalid: core output"))?;
        Ok(CreatedLocalVault {
            state: local_state(&v)?,
            account_id: text(&v, "account_id")?,
            secret_key: bytes_of(&v, "secret_key")?,
            secret_key_text: text(&v, "secret_key_text")?,
            recovery_key_text: text(&v, "recovery_key_text")?,
        })
    }

    /// Opens a device-only vault's own recovery envelope with the Recovery Key.
    pub fn open_local_recovery(&self, recovery_key_text: Vec<u8>) -> Result<()> {
        Ok(self
            .core()?
            .open_local_recovery(secret(recovery_key_text)?)?)
    }

    /// The state a prepared key change of a device-only vault leads to. Changes nothing.
    pub fn local_change(&self) -> Result<LocalVaultState> {
        let out = self.core()?.local_change()?;
        let v: Value = serde_json::from_str(&out).map_err(|_| failed("invalid: core output"))?;
        local_state(&v)
    }

    /// Returns the new Secret Key's bytes if this change created one (empty otherwise); Swift
    /// stores them in the Keychain and then overwrites its copy.
    pub fn commit_change(&self, account_json: String) -> Result<Vec<u8>> {
        Ok(self.core()?.commit_change(&account_json)?)
    }

    pub fn discard_change(&self) -> Result<()> {
        self.core()?.discard_change();
        Ok(())
    }

    // ---------------------------------------------------------------- recovery

    pub fn prepare_relogin(
        &self,
        prelogin_json: String,
        challenge_id: String,
        nonce: String,
        device_json: String,
        origin: String,
    ) -> Result<String> {
        Ok(self.core()?.prepare_relogin(
            &prelogin_json,
            &challenge_id,
            &nonce,
            &device_json,
            &origin,
        )?)
    }

    pub fn prepare_recovery_login(
        &self,
        account_id: String,
        challenge_id: String,
        nonce: String,
        recovery_key_text: Vec<u8>,
        device_json: String,
        origin: String,
    ) -> Result<String> {
        Ok(self.core()?.prepare_recovery_login(
            &account_id,
            &challenge_id,
            &nonce,
            secret(recovery_key_text)?,
            &device_json,
            &origin,
        )?)
    }

    pub fn open_recovery(
        &self,
        account_id: String,
        vmk_id: String,
        recovery_env: String,
        recovery_key_text: Vec<u8>,
    ) -> Result<()> {
        Ok(self.core()?.open_recovery(
            &account_id,
            &vmk_id,
            &recovery_env,
            secret(recovery_key_text)?,
        )?)
    }

    pub fn prepare_recovery_setup(&self, new_password: Vec<u8>) -> Result<String> {
        Ok(self.core()?.prepare_recovery_setup(secret(new_password)?)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_package_version() {
        assert_eq!(core_version(), env!("CARGO_PKG_VERSION"));
    }

    /// The flow the Swift tests run: create (fast test KDF), write, list concealed, reveal, lock.
    #[test]
    fn create_write_reveal_lock() {
        let device = r#"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#;
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA".into());
        let created = core
            .create_account(
                "test@example.test".into(),
                b"test-only password".to_vec(),
                device.into(),
                true,
            )
            .unwrap();
        assert!(core.is_unlocked());
        // The Secret Key comes back as bytes that match its Emergency Kit text, and is not
        // repeated inside the request JSON.
        assert_eq!(created.secret_key.len(), 16);
        assert_eq!(
            parse_secret_key(created.secret_key_text.clone().into_bytes()).unwrap(),
            created.secret_key
        );
        assert!(!created.request_json.contains(&created.secret_key_text));
        assert!(created.recovery_key_text.starts_with("UKR1-"));
        assert!(!created.message.is_empty() && !created.account_id.is_empty());
        let item = r#"{"schema":1,"type":"login","title":"Example","fields":{"username":"alice","password":"test-only-pw","urls":[{"url":"https://example.com","label":"website"}]}}"#;
        let id = core
            .save_item(String::new(), item.into(), "2026-11-27T10:00:00Z".into())
            .unwrap();
        let list = core.list_items().unwrap();
        assert!(list.contains("Example") && !list.contains("test-only-pw"));
        assert!(!core.get_item(id.clone()).unwrap().contains("test-only-pw"));
        assert_eq!(
            core.reveal_field(id.clone(), "password".into()).unwrap(),
            "test-only-pw"
        );
        core.lock();
        assert!(core.reveal_field(id, "password".into()).is_err());
    }

    #[test]
    fn autofill_through_the_ffi() {
        let device = r#"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"ios-app","client_version":"0.0.0"}"#;
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA".into());
        match core.autofill_candidates("[]".into()) {
            Err(CoreError::Failed { code }) => assert_eq!(code, "locked"),
            Ok(_) => unreachable!("a locked core matched"),
        }
        core.create_account(
            "a@example.test".into(),
            b"test-only password".to_vec(),
            device.into(),
            true,
        )
        .unwrap();
        let item = r#"{"schema":1,"type":"login","title":"Example","fields":{"username":"alice","password":"test-only-pw","totp":{"secret":"JBSWY3DPEHPK3PXP"},"urls":[{"url":"https://example.com","label":"website"}]}}"#;
        core.save_item(String::new(), item.into(), "2026-11-28T10:00:00Z".into())
            .unwrap();
        let hits = core
            .autofill_candidates(r#"[{"kind":"domain","value":"www.example.com"}]"#.into())
            .unwrap();
        assert!(hits.contains("\"same_site\"") && hits.contains("alice"));
        let ids = core.credential_identities().unwrap();
        assert!(ids.contains("example.com") && ids.contains("alice"));
        for out in [&hits, &ids] {
            assert!(!out.contains("test-only-pw") && !out.contains("JBSWY3DPEHPK3PXP"));
        }
        core.lock();
        match core.credential_identities() {
            Err(CoreError::Failed { code }) => assert_eq!(code, "locked"),
            Ok(_) => unreachable!("a locked core listed identities"),
        }
    }

    fn code(e: CoreError) -> String {
        let CoreError::Failed { code } = e;
        code
    }

    /// Password session with a cached account state, as the app has after sign-in.
    fn full_core() -> Arc<Core> {
        let device = r#"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#;
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA".into());
        let created = core
            .create_account(
                "bio@example.test".into(),
                b"test-only password".to_vec(),
                device.into(),
                true,
            )
            .unwrap();
        let request: Value = serde_json::from_str(&created.request_json).unwrap();
        let payload = b64::decode(request["payload"].as_str().unwrap()).unwrap();
        let mut state: Value = serde_json::from_slice(&payload).unwrap();
        state["keyset_version"] = serde_json::json!(1);
        state["vault_seq"] = serde_json::json!(0);
        state["min_client_version"] = serde_json::json!("0.0.0");
        core.set_account(state.to_string()).unwrap();
        core
    }

    /// Seal, lock, unlock through the FFI; a vault-only session refuses password operations.
    #[test]
    fn biometric_round_trip_and_refusals_through_the_ffi() {
        const NOW: u64 = 1_800_000_000;
        const BOOT: u64 = 1_790_000_000;
        let core = full_core();
        let item = r#"{"schema":1,"type":"login","title":"Example","fields":{"username":"alice","password":"test-only-pw","urls":[{"url":"https://example.com","label":"website"}]}}"#;
        let id = core
            .save_item(String::new(), item.into(), "2026-11-28T10:00:00Z".into())
            .unwrap();
        assert!(core.has_password_session());
        let seal = core.seal_biometric(NOW, BOOT).unwrap();
        assert_eq!(seal.unlock_key.len(), 32);
        assert!(!seal.wrap.is_empty());
        core.lock();
        assert!(!core.has_password_session());
        // Wrong length: the one `decrypt` code, nothing unlocked.
        assert_eq!(
            code(
                core.unlock_biometric(vec![7; 31], seal.wrap.clone(), NOW, BOOT)
                    .unwrap_err()
            ),
            "decrypt"
        );
        // Expired and rebooted: the same code.
        for (now, boot) in [(NOW + 15 * 86_400, BOOT), (NOW, BOOT + 1)] {
            assert_eq!(
                code(
                    core.unlock_biometric(seal.unlock_key.clone(), seal.wrap.clone(), now, boot)
                        .unwrap_err()
                ),
                "decrypt"
            );
        }
        assert!(!core.is_unlocked());
        core.unlock_biometric(
            seal.unlock_key.clone(),
            seal.wrap.clone(),
            NOW + 86_400,
            BOOT,
        )
        .unwrap();
        assert!(core.is_unlocked() && !core.has_password_session());
        assert_eq!(
            core.reveal_field(id, "password".into()).unwrap(),
            "test-only-pw"
        );
        // Vault-only: no export, no Secret Key, no new seal.
        assert_eq!(
            code(core.secret_key_text().unwrap_err()),
            "password_required"
        );
        assert_eq!(
            code(core.seal_biometric(NOW, BOOT).err().unwrap()),
            "password_required"
        );
    }

    #[test]
    fn secrets_that_are_not_utf8_are_refused() {
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA".into());
        match core.unlock(vec![0xff, 0xfe], vec![0; 16]) {
            Err(CoreError::Failed { code }) => assert_eq!(code, "invalid: utf8"),
            Ok(()) => unreachable!("invalid UTF-8 was accepted"),
        }
    }

    #[test]
    fn locked_core_returns_codes_only() {
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA".into());
        assert!(!core.is_unlocked());
        match core.list_items() {
            Err(CoreError::Failed { code }) => assert_eq!(code, "locked"),
            Ok(_) => unreachable!("a locked core listed items"),
        }
    }
}
