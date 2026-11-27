//! Swift API for the Apple apps (ADR 0019, R-NAT-1/2): a thin UniFFI wrapper over
//! [`client_core::Core`], the same session the web app uses through `wasm-bindings`.
//!
//! Rules (same as the web binding, overview §5):
//! - Swift gets an opaque `Core` object. No function returns a VMK, DEK, KEK or the account
//!   auth key. Secrets only come out where the web API already releases them: one concealed field
//!   at a time (`reveal_field`), the Secret Key for the Emergency Kit / local storage
//!   (`secret_key_text`, `parse_secret_key`, `commit_change`, account creation output).
//! - Passwords and keys passed in are owned `String`/`Vec<u8>` that `client-core` wraps in
//!   `Zeroizing`, so the Rust copies are wiped. Swift should overwrite its own buffers.
//! - Errors carry only the non-secret code from `client-core`.
//!
//! No hand-written `unsafe` here; the UniFFI scaffolding generates the FFI glue.

use std::sync::{Arc, Mutex, MutexGuard};

uniffi::setup_scaffolding!();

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

/// Version of the urkey core in this library.
#[uniffi::export]
pub fn core_version() -> String {
    client_core::core_version()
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
pub fn parse_secret_key(text: String) -> Result<Vec<u8>> {
    Ok(client_core::Core::parse_secret_key(text)?)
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
pub fn import_ssh(pem: String, passphrase: String) -> Result<String> {
    Ok(client_core::Core::import_ssh(pem, passphrase)?)
}

/// The vault core: all secret state for one account on this device. Swift must use one `Core`
/// from one actor (ADR 0020); the mutex only makes the object safe to share across threads.
#[derive(uniffi::Object)]
pub struct Core {
    inner: Mutex<client_core::Core>,
}

// Holds every key of the unlocked vault: fail the build if it gains `Debug` (O-2).
client_core::assert_not_debug!(Core);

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
        if let Ok(mut c) = self.core() {
            c.lock();
        }
    }

    // ---------------------------------------------------------------- account creation and login

    pub fn create_account(
        &self,
        email: String,
        password: String,
        device_json: String,
        fast_kdf: bool,
    ) -> Result<String> {
        Ok(self
            .core()?
            .create_account(&email, password, &device_json, fast_kdf)?)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn prepare_login(
        &self,
        prelogin_json: String,
        password: String,
        secret_key_text: String,
        challenge_id: String,
        nonce: String,
        device_json: String,
        origin: String,
    ) -> Result<String> {
        Ok(self.core()?.prepare_login(
            &prelogin_json,
            password,
            secret_key_text,
            &challenge_id,
            &nonce,
            &device_json,
            &origin,
        )?)
    }

    pub fn unlock(&self, password: String, secret_key: Vec<u8>) -> Result<()> {
        Ok(self.core()?.unlock(password, secret_key)?)
    }

    pub fn unlock_with_rotation(
        &self,
        password: String,
        secret_key: Vec<u8>,
        old_account_json: String,
        new_account_json: String,
    ) -> Result<()> {
        Ok(self.core()?.unlock_with_rotation(
            password,
            secret_key,
            &old_account_json,
            &new_account_json,
        )?)
    }

    pub fn secret_key_text(&self) -> Result<String> {
        Ok(self.core()?.secret_key_text()?)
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

    pub fn export_vault(&self, now_ms: i64) -> Result<String> {
        Ok(self.core()?.export_vault(now_ms)?)
    }

    pub fn restore_export(
        &self,
        json_text: String,
        password: String,
        secret_key_text: String,
        now: String,
    ) -> Result<u32> {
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

    pub fn prepare_password_change(&self, new_password: String) -> Result<String> {
        Ok(self.core()?.prepare_password_change(new_password)?)
    }

    pub fn prepare_secret_key_rotation(&self, password: String) -> Result<String> {
        Ok(self.core()?.prepare_secret_key_rotation(password)?)
    }

    pub fn prepare_recovery_key(&self) -> Result<String> {
        Ok(self.core()?.prepare_recovery_key()?)
    }

    pub fn prepare_rekey(&self, password: String, expected_vault_seq: u64) -> Result<String> {
        Ok(self.core()?.prepare_rekey(password, expected_vault_seq)?)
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
        recovery_key_text: String,
        device_json: String,
        origin: String,
    ) -> Result<String> {
        Ok(self.core()?.prepare_recovery_login(
            &account_id,
            &challenge_id,
            &nonce,
            recovery_key_text,
            &device_json,
            &origin,
        )?)
    }

    pub fn open_recovery(
        &self,
        account_id: String,
        vmk_id: String,
        recovery_env: String,
        recovery_key_text: String,
    ) -> Result<()> {
        Ok(self
            .core()?
            .open_recovery(&account_id, &vmk_id, &recovery_env, recovery_key_text)?)
    }

    pub fn prepare_recovery_setup(&self, new_password: String) -> Result<String> {
        Ok(self.core()?.prepare_recovery_setup(new_password)?)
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
        core.create_account(
            "test@example.test".into(),
            "test-only password".into(),
            device.into(),
            true,
        )
        .unwrap();
        assert!(core.is_unlocked());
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
    fn locked_core_returns_codes_only() {
        let core = Core::new("AAAAAAAAAAAAAAAAAAAAAA".into());
        assert!(!core.is_unlocked());
        match core.list_items() {
            Err(CoreError::Failed { code }) => assert_eq!(code, "locked"),
            Ok(_) => unreachable!("a locked core listed items"),
        }
    }
}
