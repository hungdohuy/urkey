# 0029. Post-quantum sign-in and a 256-bit Secret Key

- Status: **Proposed** (owner to accept; nothing is built). If accepted it supersedes ADR 0003 for the key
  types and message formats, and the device-key part of ADR 0006. The rest of both stays in force.
- Date: 2026-12-25 (owner request)
- Specification: [`../security/cryptographic-design-v2.md`](../security/cryptographic-design-v2.md) (draft)
- Requirements: R-PQ-1…10 (draft, in the specification §11). Related: threat model T-1, T-2, T-17; R-SEC-2, R-SEC-3.

## Context
A large quantum computer would break elliptic-curve signatures (Shor) and halve the strength of symmetric keys in
the best case for an attacker (Grover). Today:

- **Vault contents** use 256-bit symmetric keys only. No public-key step protects them, so recorded ciphertext
  does not become readable. This part is already in good shape.
- **The Secret Key is 128 bits.** An attacker who has the server's data *and* knows the master password faces 2^128
  classical work, or about 2^64 sequential Grover steps. NIST still treats 128-bit symmetric keys as acceptable; it is
  the smallest margin in the design.
- **Sign-in uses Ed25519** (account, recovery and device keys). Someone with a quantum computer and a public key could
  sign in as the user: fetch ciphertext, change keys, remove devices, destroy data. They still could not read the vault.
  The public keys are not published; they are in the server's database and in TLS traffic.

No such computer is publicly known. The reason to act now is cost: only test data exists, so formats can still change
without migrating anyone, and the independent review (M2) can cover the final design once instead of twice.

## Decision
1. **Hybrid signatures: Ed25519 and ML-DSA-65 (FIPS 204), both required.** Every account, recovery and device key becomes
   a pair. Both halves sign the same message, and the server accepts only if both verify.
2. **A 256-bit Secret Key**, written `UK2-` + 13 groups. The Recovery Key is already 256 bits; it gets a `UKR2-` prefix
   because its sign-in key changes too.
3. **The prefix pins the version.** A client holding a `UK2-`/`UKR2-` key never uses the old scheme, whatever the server says.
   There is no negotiation, so there is nothing to downgrade.
4. **Clean break.** Suite 1 (today's scheme) is removed instead of kept beside suite 2. Existing test accounts are recreated.
5. **ML-DSA device keys are software keys on every platform.** Browsers cannot be relied on for ML-DSA (measured: Playwright's
   Chromium 153 refuses it). On the web the seed is wrapped by the non-extractable key that already wraps the Secret Key;
   the Ed25519 half stays a non-extractable browser key.
6. **Clients sign with RustCrypto `ml-dsa`; the Worker verifies with its built-in WebCrypto** (`webcrypto_modern_algorithms`). The server
   still does no vault cryptography.
7. **Do it before M2**, so the independent reviewer sees suite 2 and no real data exists yet.

## What the prototype showed (2026-12-25, throwaway code, not in the repository)

| Check | Result |
|-------|--------|
| `ml-dsa` 0.1.3 signs in Rust, `workerd` 1.20261123.1 (the pinned version) verifies | accepted; tampered, shortened and wrong-context signatures refused |
| The same without the compatibility flag | not available: the flag is required |
| Sizes | public key 1,952 B, signature 3,309 B |
| Native, Apple silicon, per operation | key generation 0.12 ms, signing 0.23 ms, verification 0.02 ms |
| WASM in Node 22, per operation | key generation 0.16 ms, signing 0.63 ms |
| Added WASM size | about 67 KB, 19 KB compressed (the app's WASM is 1.48 MB) |

Next to Argon2id (150–320 ms) the extra signing time is not noticeable.

## Risks
- **`ml-dsa` has never been independently audited**, and its own documentation says so. Two flaws were published in January 2026
  (a signing timing leak, CVE-2026-22705, and lax verification, CVE-2026-24850), both fixed before 0.1.0. Three things limit
  the damage: Ed25519 must also verify; the ML-DSA seed is an independent HKDF output, so leaking it reveals nothing about vault keys; and
  the verifier is BoringSSL in the Worker, not this crate.
- **The Worker API follows a draft** and Cloudflare says it may change. It is isolated in one function, covered by shared vectors, with
  the compatibility date pinned. Fallback: verify with the same Rust crate compiled to WASM in the Worker.
- **Longer to type.** 53 characters instead of 27 when enrolling a device by hand. Pasting from the saved kit works as today.

## Alternatives considered
- **ML-DSA alone:** simpler, but one bug in a young library would break sign-in. Rejected.
- **Composite ML-DSA (RFC 10073, November 2026):** the same idea in one standard format, aimed at certificates. WebCrypto has no composite
  algorithm, so the Worker would need its own combiner. Two ordinary signatures give the same "both must be broken" property with
  the APIs we have.
- **ML-DSA-44 or -87:** -44 is smaller at a lower level; -87 costs 2,592 B keys and 4,627 B signatures. -65 is the middle level.
- **SLH-DSA (hash-based):** the most conservative assumptions, but signatures of 7.9 KB and up and slow signing. Not offered by Workers.
- **HMAC challenge with a shared secret:** quantum-safe and tiny, but the server would hold a secret that lets a database thief sign in. Rejected (ADR 0003).
- **192-bit Secret Key:** 40 characters in eight groups of five and a 2^96 quantum margin. A reasonable compromise if 53 characters
  is too long; see the owner's question PQ-Q2.
- **Upgrade accounts in place:** specified in the draft §9 for the case where data must be kept. It needs both suites in every client
  for a while.
- **Secure Enclave ML-DSA keys** (CryptoKit, iOS/macOS 26): better protection of the device key on Apple devices, but a second signing
  implementation. A good later step; the wire format allows it.

## Consequences
- **Not everything becomes post-quantum.** SSH keys stay Ed25519 / P-256 until OpenSSH and servers move. TLS certificates and the
  delivery of the web app stay classical (T-3). The API's TLS already offers a hybrid key exchange (X25519MLKEM768, checked live), but `urk` does not use
  it: its TLS provider, `ring`, has none. Until this ships, UrKey may call its **vault encryption**
  post-quantum safe (T-33) and must say that sign-in is not. Afterwards it may also say "post-quantum sign-in", never "post-quantum" without qualification.
- Every client and the Worker change together; older clients get `426 update_required`.
- Encrypted exports made before the change can't be restored afterwards. Emergency Kits must be printed again.
- `CLAUDE.md` needs two owner edits: `ml-dsa` in the list of allowed crates, and "verifies Ed25519 **and ML-DSA-65** signatures" for the Worker.
