//! WebAssembly API for the web app (`docs/architecture/overview.md` §5, D-17, ADR 0013).
//!
//! A thin wrapper over [`client_core::Core`] (ADR 0019): every method converts JavaScript
//! arguments (numbers arrive as `f64`), delegates, and turns errors into their short string
//! code. All logic, including what may leave the core, lives in `client-core`. The exported
//! JavaScript API is unchanged from before the move.

use client_core::CoreError;
use wasm_bindgen::prelude::*;

type JsResult<T> = Result<T, JsValue>;

fn js<T>(r: client_core::Result<T>) -> JsResult<T> {
    r.map_err(|e: CoreError| JsValue::from_str(e.code()))
}

/// JS numbers for times and sequence numbers: negative or NaN become 0.
fn uint(n: f64) -> u64 {
    n.max(0.0) as u64
}

/// Version of the urkey core compiled into this WASM module.
#[wasm_bindgen(js_name = coreVersion)]
pub fn core_version() -> String {
    client_core::core_version()
}

/// The vault core: all secret state for one account on this device.
#[wasm_bindgen]
pub struct Core {
    inner: client_core::Core,
}

// Holds every key of the unlocked vault: fail the build if it gains `Debug` (O-2).
client_core::assert_not_debug!(Core);

#[wasm_bindgen]
impl Core {
    /// `device_id` is this device's base64url id (stored by the app).
    #[wasm_bindgen(constructor)]
    pub fn new(device_id: &str) -> Core {
        Core {
            inner: client_core::Core::new(device_id),
        }
    }

    // ---------------------------------------------------------------- state

    pub fn set_account(&mut self, account_json: &str) -> JsResult<()> {
        js(self.inner.set_account(account_json))
    }

    pub fn load_sync(&mut self, json: &str) -> JsResult<()> {
        js(self.inner.load_sync(json))
    }

    pub fn export_sync(&self) -> JsResult<String> {
        js(self.inner.export_sync())
    }

    pub fn is_unlocked(&self) -> bool {
        self.inner.is_unlocked()
    }

    pub fn lock(&mut self) {
        self.inner.lock()
    }

    // ---------------------------------------------------------------- local Secret Key wrap

    pub fn local_wrap_context(&self, account_id: &str) -> JsResult<String> {
        js(self.inner.local_wrap_context(account_id))
    }

    // ---------------------------------------------------------------- account creation and login

    pub fn create_account(
        &mut self,
        email: &str,
        password: String,
        device_json: &str,
        fast_kdf: bool,
    ) -> JsResult<String> {
        js(self
            .inner
            .create_account(email, password, device_json, fast_kdf))
    }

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
    ) -> JsResult<String> {
        js(self.inner.prepare_login(
            prelogin_json,
            password,
            secret_key_text,
            challenge_id,
            nonce,
            device_json,
            origin,
        ))
    }

    pub fn refresh_message(account_id: &str, nonce: &str, device_id: &str) -> JsResult<Vec<u8>> {
        js(client_core::Core::refresh_message(
            account_id, nonce, device_id,
        ))
    }

    pub fn unlock(&mut self, password: String, secret_key: Vec<u8>) -> JsResult<()> {
        js(self.inner.unlock(password, secret_key))
    }

    pub fn unlock_with_rotation(
        &mut self,
        password: String,
        secret_key: Vec<u8>,
        old_account_json: &str,
        new_account_json: &str,
    ) -> JsResult<()> {
        js(self.inner.unlock_with_rotation(
            password,
            secret_key,
            old_account_json,
            new_account_json,
        ))
    }

    pub fn parse_secret_key(text: String) -> JsResult<Vec<u8>> {
        js(client_core::Core::parse_secret_key(text))
    }

    pub fn secret_key_text(&self) -> JsResult<String> {
        js(self.inner.secret_key_text())
    }

    // ---------------------------------------------------------------- sync

    pub fn apply_changes(&mut self, json_text: &str) -> JsResult<String> {
        js(self.inner.apply_changes(json_text))
    }

    pub fn cursor(&self) -> f64 {
        self.inner.cursor() as f64
    }

    pub fn prepare_push(&mut self) -> JsResult<String> {
        js(self.inner.prepare_push())
    }

    pub fn apply_push(&mut self, request_json: &str, response_json: &str) -> JsResult<String> {
        js(self.inner.apply_push(request_json, response_json))
    }

    pub fn begin_resync(&mut self) {
        self.inner.begin_resync()
    }

    pub fn begin_rotation(&mut self) -> JsResult<()> {
        js(self.inner.begin_rotation())
    }

    pub fn finish_rotation(&mut self) -> JsResult<()> {
        js(self.inner.finish_rotation())
    }

    pub fn status(&self) -> JsResult<String> {
        js(self.inner.status())
    }

    // ---------------------------------------------------------------- items

    pub fn list_items(&self) -> JsResult<String> {
        js(self.inner.list_items())
    }

    pub fn get_item(&self, id: &str) -> JsResult<String> {
        js(self.inner.get_item(id))
    }

    pub fn get_item_for_edit(&self, id: &str) -> JsResult<String> {
        js(self.inner.get_item_for_edit(id))
    }

    pub fn reveal_field(&self, id: &str, field: &str) -> JsResult<String> {
        js(self.inner.reveal_field(id, field))
    }

    pub fn save_item(&mut self, id: &str, item_json: &str, now: &str) -> JsResult<String> {
        js(self.inner.save_item(id, item_json, now))
    }

    pub fn delete_item(&mut self, id: &str) -> JsResult<()> {
        js(self.inner.delete_item(id))
    }

    pub fn restore_item(&mut self, id: &str, item_json: &str, now: &str) -> JsResult<String> {
        js(self.inner.restore_item(id, item_json, now))
    }

    pub fn list_vaults(&self) -> JsResult<String> {
        js(self.inner.list_vaults())
    }

    pub fn save_vault(&mut self, id: &str, name: &str, now: &str) -> JsResult<String> {
        js(self.inner.save_vault(id, name, now))
    }

    pub fn delete_vault(&mut self, id: &str) -> JsResult<()> {
        js(self.inner.delete_vault(id))
    }

    pub fn move_item(&mut self, id: &str, vault_id: &str, now: &str) -> JsResult<()> {
        js(self.inner.move_item(id, vault_id, now))
    }

    pub fn export_vault(&self, now_ms: f64) -> JsResult<String> {
        js(self.inner.export_vault(now_ms as i64))
    }

    pub fn restore_export(
        &mut self,
        json_text: &str,
        password: String,
        secret_key_text: String,
        now: &str,
    ) -> JsResult<u32> {
        js(self
            .inner
            .restore_export(json_text, password, secret_key_text, now))
    }

    pub fn totp(&self, id: &str, unix_seconds: f64) -> JsResult<String> {
        js(self.inner.totp(id, uint(unix_seconds)))
    }

    pub fn totp_preview(config_json: &str, unix_seconds: f64) -> JsResult<String> {
        js(client_core::Core::totp_preview(
            config_json,
            uint(unix_seconds),
        ))
    }

    pub fn parse_otpauth(uri: &str) -> JsResult<String> {
        js(client_core::Core::parse_otpauth(uri))
    }

    pub fn search(&self, query: &str) -> JsResult<String> {
        js(self.inner.search(query))
    }

    pub fn generate_password(options_json: &str) -> JsResult<String> {
        js(client_core::Core::generate_password(options_json))
    }

    pub fn generate_passphrase(options_json: &str) -> JsResult<String> {
        js(client_core::Core::generate_passphrase(options_json))
    }

    pub fn import_ssh(pem: String, passphrase: String) -> JsResult<String> {
        js(client_core::Core::import_ssh(pem, passphrase))
    }

    // ---------------------------------------------------------------- conflicts and events

    pub fn conflicts(&self) -> JsResult<String> {
        js(self.inner.conflicts())
    }

    pub fn open_conflict(&self, id: &str) -> JsResult<String> {
        js(self.inner.open_conflict(id))
    }

    pub fn resolve_conflict(&mut self, id: &str, choice: &str) -> JsResult<()> {
        js(self.inner.resolve_conflict(id, choice))
    }

    pub fn events(&self) -> JsResult<String> {
        js(self.inner.events())
    }

    pub fn ack_event(&mut self, seq: f64) {
        self.inner.ack_event(uint(seq))
    }

    pub fn accept_server_rollback(&mut self) {
        self.inner.accept_server_rollback()
    }

    // ---------------------------------------------------------------- step-up key changes

    pub fn stepup_request(
        &self,
        operation: &str,
        payload_json: &str,
        challenge_id: &str,
        nonce: &str,
    ) -> JsResult<String> {
        js(self
            .inner
            .stepup_request(operation, payload_json, challenge_id, nonce))
    }

    pub fn prepare_password_change(&mut self, new_password: String) -> JsResult<String> {
        js(self.inner.prepare_password_change(new_password))
    }

    pub fn prepare_secret_key_rotation(&mut self, password: String) -> JsResult<String> {
        js(self.inner.prepare_secret_key_rotation(password))
    }

    pub fn prepare_recovery_key(&mut self) -> JsResult<String> {
        js(self.inner.prepare_recovery_key())
    }

    pub fn prepare_rekey(&mut self, password: String, expected_vault_seq: f64) -> JsResult<String> {
        js(self.inner.prepare_rekey(password, uint(expected_vault_seq)))
    }

    pub fn commit_change(&mut self, account_json: &str) -> JsResult<Vec<u8>> {
        js(self.inner.commit_change(account_json))
    }

    pub fn discard_change(&mut self) {
        self.inner.discard_change()
    }

    // ---------------------------------------------------------------- recovery

    pub fn prepare_relogin(
        &self,
        prelogin_json: &str,
        challenge_id: &str,
        nonce: &str,
        device_json: &str,
        origin: &str,
    ) -> JsResult<String> {
        js(self
            .inner
            .prepare_relogin(prelogin_json, challenge_id, nonce, device_json, origin))
    }

    pub fn prepare_recovery_login(
        &self,
        account_id: &str,
        challenge_id: &str,
        nonce: &str,
        recovery_key_text: String,
        device_json: &str,
        origin: &str,
    ) -> JsResult<String> {
        js(self.inner.prepare_recovery_login(
            account_id,
            challenge_id,
            nonce,
            recovery_key_text,
            device_json,
            origin,
        ))
    }

    pub fn open_recovery(
        &mut self,
        account_id: &str,
        vmk_id: &str,
        recovery_env: &str,
        recovery_key_text: String,
    ) -> JsResult<()> {
        js(self
            .inner
            .open_recovery(account_id, vmk_id, recovery_env, recovery_key_text))
    }

    pub fn prepare_recovery_setup(&mut self, new_password: String) -> JsResult<String> {
        js(self.inner.prepare_recovery_setup(new_password))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_package_version() {
        assert_eq!(core_version(), env!("CARGO_PKG_VERSION"));
    }

    #[test]
    fn js_numbers_clamp_to_unsigned() {
        assert_eq!(uint(-5.0), 0);
        assert_eq!(uint(f64::NAN), 0);
        assert_eq!(uint(1_700_000_000.9), 1_700_000_000);
    }
}
