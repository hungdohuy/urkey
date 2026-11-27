# 0019. Shared client core, exposed to Swift with UniFFI

- Status: **Accepted** (owner approved 2026-11-27, O-16)
- Date: 2026-11-27
- Requirements: R-NAT-1, R-NAT-2, R-NAT-3

## Context
The web app talks to the Rust core through `crates/wasm-bindings` (ADR 0013). That crate is not
only glue: its `Core` type (about 1,100 lines) holds the unlocked session, the sync state, the
pending key change and the rules for what leaves the core (concealed fields released one at a
time, the exact bytes the platform must sign). The CLI has its own copy of part of this logic in
`crates/cli`. The native apps need the same behaviour from Swift. Copying it a third time would
let the clients drift on security-relevant rules.

## Decision
1. **New crate `client-core`** (`crates/client-core`, `#![forbid(unsafe_code)]`): the
   platform-neutral session API moved out of `wasm-bindings`. It owns the unlocked state and
   exposes plain Rust methods with typed inputs and outputs (no `JsValue`, no FFI types).
   Dependency direction becomes
   `crypto-core` ← `vault-core` ← `sync-core` ← `client-core` ← {`wasm-bindings`, `apple-ffi`},
   with `cli` and `ssh-agent` unchanged for now (the CLI may move onto `client-core` later in a
   separate change).
2. **`wasm-bindings` becomes a thin wrapper**: the same exported JavaScript API as today, each
   method converting arguments and delegating. The web app does not change. Its existing unit,
   Playwright and canary tests are the regression check for the move.
3. **New crate `apple-ffi`** (`crates/apple-ffi`): a UniFFI wrapper (`uniffi` with proc-macros,
   exact version pinned and reviewed in the PR that adds it) exposing a `Core` object with the
   same handle-based API. Generated Swift bindings are build output, not committed.
   - Secrets cross the boundary only where the web API already lets them: the password and
     Secret Key go in (as `Vec<u8>` that the Rust side wipes), and only `reveal_field`,
     `secret_key_text` and the Emergency Kit come out.
   - No `Debug` on any FFI record that can hold a secret; `apple-ffi` gets its own
     `assert_not_debug!` list.
   - UniFFI's generated scaffolding contains `unsafe`; that is why it lives in its own crate,
     outside the three core crates that forbid `unsafe`.
4. **Packaging**: a script (`scripts/apple.sh`) builds `apple-ffi` as a static library for
   `aarch64-apple-darwin`, `x86_64-apple-darwin`, `aarch64-apple-ios` and
   `aarch64-apple-ios-sim`, combines them into an `UrkeyCore.xcframework`, and generates the
   Swift sources into a local Swift package `apps/apple/UrkeyCore`.

## Alternatives considered
- **Hand-written C ABI + Swift wrapper** (`cbindgen`): no extra dependency, but every function
  needs manual memory and error handling on both sides; more `unsafe` to review.
- **`swift-bridge`**: smaller, but less used and no object/handle lifetimes as complete as
  UniFFI's.
- **Keep logic in `wasm-bindings` and call it from Swift via a WASM runtime**: adds a runtime
  and loses native Keychain/Argon2 speed; rejected.
- **Re-implement client logic in Swift**: two implementations of security rules; rejected.

## Consequences
- One new third-party dependency family (`uniffi`, plus its build-time crates) enters the
  workspace; `cargo deny` must pass and it is reviewed in the PR (threat model T-15).
- The move of `Core` into `client-core` is a pure refactor and lands first, on its own, with
  the web tests green before any Swift work.
- `xcframework` build output and generated bindings are git-ignored, like `apps/web/src/wasm`.
