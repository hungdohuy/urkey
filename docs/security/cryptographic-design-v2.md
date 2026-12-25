# Cryptographic Design, suite 2 (post-quantum sign-in, 256-bit Secret Key)

Status: **Draft, not approved, not implemented.** Written 2026-12-25 at the owner's request with
[ADR 0029](../decisions/0029-post-quantum-authentication.md) (proposed). Until the owner accepts it,
[`cryptographic-design.md`](cryptographic-design.md) ("v1") is the only binding specification.

This document lists **only what changes**. Everything not mentioned (AEAD, nonces, item formats, VMK and DEK handling, VMK
rotation, biometric unlock, TOTP, errors, randomness) stays exactly as in v1. Notation is v1 §1. On approval the text is merged into
v1's sections and this file is deleted.

## 1. Goal and limits

**Goal.** An attacker with a large quantum computer, a full copy of the server's database and recorded traffic can neither read a
vault nor sign in as its user.

| Part | v1 | Suite 2 | Best known quantum attack on suite 2 |
|------|----|---------|--------------------------------------|
| Item, envelope and key wrapping (XChaCha20-Poly1305) | 256-bit keys | unchanged | Grover, ~2^128 |
| Secret Key, when the attacker also knows the password | 128 bits, ~2^64 Grover steps | 256 bits | Grover, ~2^128 |
| Recovery Key | 256 bits | unchanged strength | Grover, ~2^128 |
| Account, recovery and device signatures | Ed25519: **broken by Shor** | Ed25519 **and** ML-DSA-65 | none practical (NIST category 3) |
| Session tokens, 256-bit | fine | unchanged | Grover, ~2^128 |
| Setup codes, 128-bit, 7 days, online only | fine | unchanged | not applicable (rate-limited) |

**Not covered:** SSH keys stored in the vault, TLS certificates, code signing and delivery of the web app (T-3), a compromised unlocked
device, and guessing a weak master password on a stolen device. The Secret Key does not help in that last case, because the device has it.

## 2. Suite identifier

`suite = 0x02` (one byte) stands for: §4 derivation, hybrid Ed25519 + ML-DSA-65 signatures, §6 messages.

- `suite` is part of every signed message, and all new labels start with `urkey/v2/`, so nothing made for one suite is valid in the other.
- **Pinning.** The key prefix decides: `UK2-` and `UKR2-` mean suite 2. Clients never take the suite from the server. A client built for
  suite 2 has no suite-1 signing code (§9 describes the one exception, if the owner chooses the upgrade path).
- The server stores `suite` per account and refuses any other value.

## 3. Primitives and secrets

New primitive:

| Primitive | Standard | Implementation | Used for |
|-----------|----------|----------------|----------|
| ML-DSA-65 | FIPS 204 | clients: `ml-dsa` (RustCrypto, exact version pinned, ≥ 0.1.3, feature `zeroize`); Worker: WebCrypto (verify only) | Account, recovery and device authentication, always together with Ed25519 |

Changed secrets:

| Name | v1 | Suite 2 |
|------|----|---------|
| `ASK` | 16 B | **32 B**, `RAND(32)` |
| `RK` | 32 B | 32 B, new prefix |
| Device key | Ed25519 | Ed25519 + ML-DSA-65, from **two independent** random values |

Encodings (v1 §3.2 alphabet, check symbol and grouping rule):

| Secret | Format |
|--------|--------|
| `ASK` | `UK2-` + 52 payload characters + 1 check character, 13 groups of 4, check character in the last group |
| `RK` | `UKR2-` + the same shape |

`UK1-` and `UKR1-` are refused with a non-secret message that says the key belongs to an older version. The remaining payload bits after 256
must be zero (as v1 does for `RK`).

## 4. Key derivation

### 4.1 Unlock root

```text
P  = Argon2id(...)                                         # exactly v1 §4.1, §4.2
U  = HKDF-Extract(salt = LP("urkey/v2/unlock-root") ‖ account_id,
                  ikm  = P ‖ ASK)                          # 32 ‖ 32 bytes, fixed lengths
KEK_unlock    = HKDF-Expand(U, "urkey/v2/kek/unlock",             32)
auth_ed_seed  = HKDF-Expand(U, "urkey/v2/auth/account-ed25519",   32)
auth_pq_seed  = HKDF-Expand(U, "urkey/v2/auth/account-ml-dsa-65", 32)
```

### 4.2 Recovery root

```text
R  = HKDF-Extract(salt = LP("urkey/v2/recovery-root") ‖ account_id, ikm = RK)
KEK_recovery  = HKDF-Expand(R, "urkey/v2/kek/recovery",            32)
rauth_ed_seed = HKDF-Expand(R, "urkey/v2/auth/recovery-ed25519",   32)
rauth_pq_seed = HKDF-Expand(R, "urkey/v2/auth/recovery-ml-dsa-65", 32)
```

### 4.3 Hybrid key pair

```text
(ed_sk, ed_pk) = Ed25519.from_seed(ed_seed)                # RFC 8032
(pq_sk, pq_pk) = ML-DSA-65.KeyGen_internal(ξ = pq_seed)    # FIPS 204, Algorithm 6
hybrid_pk      = ed_pk (32) ‖ pq_pk (1952)                 # 1984 bytes, fixed
key_id         = SHA-256("urkey/v2/pk" ‖ hybrid_pk)        # 32 bytes, used in messages
```

Device keys: `ed` and `pq` seeds come from separate `RAND(32)` calls. Account and recovery seeds are separate HKDF outputs. So the compromise
of one half says nothing about the other half, nor about any `KEK`.

### 4.4 Key separation (additions to v1 §4.4)

| Key | From | Used ONLY for |
|-----|------|---------------|
| `auth_ed_sk`, `auth_pq_sk` | `U` | The two halves of account signatures (§5) |
| `rauth_ed_sk`, `rauth_pq_sk` | `R` | The two halves of recovery signatures |
| device `ed_sk`, `pq_sk` | random | The two halves of device signatures |

A half is never used alone, and no other protocol uses these keys.

## 5. Hybrid signature

```text
Sign(M):
  ed_sig = Ed25519.Sign(ed_sk, M)                          # 64 bytes
  pq_sig = ML-DSA-65.Sign(pq_sk, M, ctx = "", rnd = RAND(32))   # 3309 bytes, hedged
  return ed_sig ‖ pq_sig                                   # 3373 bytes, fixed

Verify(hybrid_pk, M, sig):
  reject unless len(hybrid_pk) = 1984 and len(sig) = 3373
  a = Ed25519.Verify(ed_pk, M, ed_sig)
  b = ML-DSA-65.Verify(pq_pk, M, pq_sig, ctx = "")
  return a AND b                                           # always compute both; one uniform result
```

- **Pure ML-DSA**, not HashML-DSA. `ctx` is empty because the messages (§6) already carry a label, and both halves must sign the same bytes.
- **Hedged signing** (fresh `rnd`) is mandatory in shipped code. If the CSPRNG fails, signing fails. Deterministic signing (`rnd = 0^32`)
  exists only behind the `test-vectors` feature.
- A forger must break both algorithms. Each half covers `suite` and the signer's `key_id`, which commits to both public keys, so a half cannot
  be combined with another key.
- The exact accept/reject rules for malformed Ed25519 inputs stay those of v1. Repeated hint indices must be refused (CVE-2026-24850): a
  negative vector in §10.
- Signing and key types have no `Debug`. The crate's own `SigningKey` implements it, so it stays private inside our wrapper, which is
  listed in `assert_not_debug!`.

## 6. Signed messages

Every message starts with the same header, so no field can be left out of one of them:

```text
H(label) = LP(label) ‖ suite(1) ‖ account_id(16) ‖ LP(api_origin)
```

| Operation | Message `M` | Signed by |
|-----------|-------------|-----------|
| Create account | `H("urkey/v2/sig/create") ‖ SHA-256(payload)` | account, device |
| Login | `H("urkey/v2/sig/login") ‖ nonce(32) ‖ device_id(16) ‖ key_id(account) ‖ key_id(device)` | account, device |
| Recovery | `H("urkey/v2/sig/recovery") ‖ nonce ‖ device_id ‖ key_id(recovery) ‖ key_id(device)` | recovery, device |
| Step-up | `H("urkey/v2/sig/stepup") ‖ nonce ‖ key_id(account) ‖ LP(operation) ‖ SHA-256(payload)` | account; also the **new** account key when it is replaced |
| Refresh | `H("urkey/v2/sig/refresh") ‖ nonce ‖ device_id ‖ key_id(device)` | device |

Differences from v1, all of them stricter: the API origin is now in every message (v1 has it in login and recovery only), the recovery message
names the device id, and the signer's public key is bound. The payload of "create" already contains all three public keys.

When keys are replaced, both signatures cover the same step-up message, with `key_id(account)` the **current** key. The payload hash commits to the new key.

## 7. Local storage

| Platform | Secret Key | Device key |
|----------|------------|------------|
| Web | container kind **0x09** under the non-extractable AES-256-GCM key | Ed25519: non-extractable WebCrypto key, as today. ML-DSA seed: container kind **0x0A** under the same AES key |
| macOS, iOS, CLI | same Keychain item and attributes, 32 B | one Keychain item with `ed_seed ‖ pq_seed` (64 B), same attributes |

| kind | Object | `key_ref` | alg | Context (AAD) | Plaintext |
|------|--------|-----------|-----|---------------|-----------|
| 0x09 | Local ASK wrap, suite 2 | `device_id` | 0x02 | `account_id ‖ LP(device_id)` | `ASK` (32 B) |
| 0x0A | Local device ML-DSA seed wrap (web) | `device_id` | 0x02 | `account_id ‖ LP(device_id)` | `pq_seed` (32 B) |

New kinds keep the rule that one kind has one plaintext length. Kind 0x06 is retired and its number is never reused. All other containers keep
kind, layout and context; they cannot be confused between suites because the `KEK` labels differ.

**Honest limit on the web:** a script running on the app's origin could unwrap and copy the ML-DSA seed, which it cannot do with the Ed25519 key.
It could already *use* both keys and read an unlocked vault, so this adds little, and the copied half is useless without the other.

## 8. Server and API

- `suite` is a required integer field in account creation, login, recovery and every key change. Missing or different: `426 update_required`.
- Lengths: public keys 1984 B, signatures 3373 B. Checked before any cryptography.
- Worker verification: `importKey("raw-public", pq_pk, "ML-DSA-65")` with `compatibilityFlags: ["webcrypto_modern_algorithms"]`, in the Cloudflare
  configuration, the local configuration and the self-host server. If the algorithm is missing at start-up, `GET /v1/health` reports an error and every
  sign-in fails closed. It never falls back to Ed25519 alone.
- Unknown accounts: verify against a fixed dummy public key, so the work done does not reveal whether an account exists. The Worker
  does this for suite 1 already (`STAND_IN_PK`); suite 2 needs a stand-in for both halves.
- Finishing a recovery stays as in v1: authorised by the recovery session, which itself needed both hybrid signatures.
- D1 migration `0003`: `accounts.suite INTEGER NOT NULL DEFAULT 1`. The key columns are BLOBs already. An account or device row grows by 2–4 KB.

Body limits (base64url adds a third):

| Request | Needs about | Limit now | New limit |
|---------|-------------|-----------|-----------|
| Login, recovery | 12 KB | 8 KB | 24 KB |
| Refresh | 5 KB | 4 KB | 8 KB |
| Change password or Secret Key | 13 KB | 16 KB | 32 KB |
| Remove a device | 5 KB | 4 KB | 8 KB |
| Create account | 21 KB | 64 KB (payload 32 KB) | unchanged |

Rate limits stay. Verification takes well under a millisecond, so the larger bodies are the main cost of junk requests.

## 9. Moving existing accounts

**Recommended: clean break.** Only test data exists. The owner confirms that the live accounts may be deleted, all clients and the Worker are
released together, and accounts are created again with new setup codes. Suite-1 code is removed. A client that finds suite-1 local data says that this
vault was made by an older test version and offers to remove it; it deletes nothing by itself.

**Alternative: upgrade in place**, only if data must be kept. After a password unlock with suite 1, in one atomic transaction:

1. Generate `ASK'` (32 B), `RK'`, `kdf_salt'` and a new device id with a hybrid key pair. `VMK` and all items stay.
2. Upload both new envelopes, the two new hybrid public keys and the new device, signed by the **old** Ed25519 account key (v1 step-up message,
   operation `upgrade_suite`) and by the **new** hybrid account and device keys (suite-2 step-up message, same nonce).
3. The server sets `suite = 2`, removes every other device and session, and never accepts suite 1 for this account again.
4. The new Emergency Kit is shown and confirmed **before** the upload, so a crash cannot leave an account whose keys nobody has seen. After a lost
   response the client re-reads the account, as recovery-key rotation does (R-REC-3).

The weak point is step 2: whoever can forge Ed25519 on that day could upgrade the account themselves. That is acceptable only while no such attacker exists,
and it is one more reason to do this early.

## 10. Test vectors and checks

New set `tests/fixtures/crypto-v2/`; `crypto-v1` stays for what is unchanged and loses the retired parts.

| Set | Covers |
|-----|--------|
| `encoding.json` | `UK2-`/`UKR2-`, check character, non-zero spare bits, refused `UK1-`/`UKR1-` |
| `kdf-unlock.json`, `kdf-recovery.json` | every value of §4, up to `hybrid_pk` and `key_id` |
| `signatures.json` | exact bytes of each message in §6; deterministic hybrid signatures; one hedged signature that must verify |
| `signatures-negative.json` | only one half valid (both ways), halves swapped between keys, wrong suite, origin or operation, wrong lengths, ML-DSA non-empty context, repeated hint indices |
| `containers.json` | kinds 0x09 and 0x0A, and 0x06 refused |

- NIST ACVP vectors for ML-DSA-65 key generation, signing and verification run against `ml-dsa`.
- The same files pass in native Rust, WASM, Swift, the Worker (`workerd`) and an independent Python or OpenSSL (≥ 3.5) check.
- Fuzzing: hybrid public key, signature and `UK2-` decoders.
- The canary test (R-SEC-1) also looks for the new seeds.
- Re-measure on an iPhone: unlock time, and the AutoFill extension's memory.

## 11. Requirements (draft)

| ID | Pri | Requirement | Acceptance |
|----|-----|-------------|------------|
| R-PQ-1 | M | Every account, recovery and device signature is hybrid; both halves must verify. | Negative vectors: each half alone is refused by the Worker. |
| R-PQ-2 | M | New accounts have a 256-bit Secret Key in `UK2-` form. | Encoding and derivation vectors on all platforms. |
| R-PQ-3 | M | No downgrade: suite-2 clients cannot be made to use suite 1, and the server refuses it. | A fake server that offers suite 1 gets no signature; the API answers 426. |
| R-PQ-4 | M | All signed messages follow §6. | Byte-exact vectors in Rust and TypeScript. |
| R-PQ-5 | M | The server fails closed when ML-DSA is not available. | Worker test without the flag; self-host image test. |
| R-PQ-6 | M | `ml-dsa` is version-pinned, listed in `cargo deny`, and tested with NIST vectors. | CI. |
| R-PQ-7 | M | An independent reviewer covers suite 2 before M2. | Review report. |
| R-PQ-8 | S | `urk` uses a hybrid post-quantum TLS key exchange. | Handshake test against the live API. Needs another TLS provider than `ring`; decide separately. |
| R-PQ-9 | S | A new device can take the Secret Key from the Emergency Kit without typing 53 characters. | Paste (today), and a QR code on the printed kit if the owner wants it (PQ-Q5). |
| R-PQ-10 | M | Vault data and vault keys are never protected by quantum-breakable public-key encryption or key agreement alone, in any feature (device approval R-DEV-4, sharing). | Crypto review of every new container kind or transfer; threat model T-33. |

## 12. Stages

1. **PQ-1 — Core:** `crypto-core` (derivation, hybrid keys, encodings, kinds), vectors, ACVP, Python/OpenSSL check, fuzzing. Owner crypto review.
2. **PQ-2 — Server:** Worker verification, messages, limits, migration `0003`, self-host.
3. **PQ-3 — Clients:** `vault-core`, `client-core`, web, Apple apps with AutoFill, `urk`; storage, sign-in fields, Emergency Kit and its texts.
4. **PQ-4 — Switch:** all end-to-end suites, deploy, new accounts, update of the docs and threat model (T-1, T-2, a new row for quantum forgery).
5. **PQ-5 — Independent review**, then M2.

PQ-1 and PQ-2 can run side by side once the vectors of §10 are fixed.

## 13. Questions for the owner

| ID | Question | Proposed default |
|----|----------|------------------|
| PQ-Q1 | Accept hybrid Ed25519 + ML-DSA-65, including a library that has not been audited? | Yes, because Ed25519 stays required |
| PQ-Q2 | Secret Key of 256 bits (53 characters) or 192 bits (40 characters)? | 256 bits |
| PQ-Q3 | Clean break or upgrade in place? | Clean break, all data is test data |
| PQ-Q4 | Before or after M2? | Before |
| PQ-Q5 | Print the Secret Key as a QR code on the Emergency Kit? Easier to enter, but a photo of the page is enough to copy it (the text has the same weakness). | Not in this change; decide separately |

## 14. Sources

- NIST FIPS 204 (ML-DSA): <https://csrc.nist.gov/pubs/fips/204/final>
- RFC 10073, Composite ML-DSA (November 2026): <https://www.rfc-editor.org/rfc/rfc10073.txt>
- `ml-dsa` crate and audit notice: <https://crates.io/crates/ml-dsa>. Advisories: [GHSA-5x2r-hc65-25f9](https://github.com/RustCrypto/signatures/security/advisories/GHSA-5x2r-hc65-25f9), [GHSA-hcp2-x6j4-29j7](https://github.com/advisories/GHSA-hcp2-x6j4-29j7)
- Cloudflare Workers Web Crypto: <https://developers.cloudflare.com/workers/runtime-apis/web-crypto/>
- Apple platform security, quantum-secure cryptography: <https://support.apple.com/guide/security/secc7c82e533/web>
