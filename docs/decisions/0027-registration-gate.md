# 0027. Registration gate

- Status: **Proposed** (owner to accept). Supersedes nothing; amends `docs/architecture/api.md`
  (`POST /v1/accounts`, `GET /v1/health`) and narrows the accepted exception M-1 (threat model T-17).
- Date: 2026-11-29
- Requirements: R-ACC-1 (account creation), R-SEC-1 (the token is never logged). Related: threat model T-17, T-26;
  ADR 0018 (self-hosting).

## Context
UrKey is a single-user product (threat model §1), but the API does not know that. `POST /v1/accounts`
accepts any well-formed, correctly signed request from anyone who can reach the Worker; the only limit
is 10 creations per hour per IP. A public deployment therefore:

- lets strangers create accounts and store up to `MAX_ITEMS` ciphertext records each, without bound
  on the number of accounts (D1 storage and request cost fall on the owner);
- gives anyone a full session to exercise the authenticated endpoints (sync, devices, step-up), which
  enlarges the surface an attacker can probe for bugs;
- answers `409 email_taken` to anyone, the enumeration oracle accepted as M-1.

Account isolation is not the problem: every authenticated query is scoped by the session's
`account_id`, so another account cannot read or change the owner's data. The gap is who may become
an account at all.

## Decision
Add a server-side registration gate, checked in `createAccount` right after the existing rate limit
and **before** the payload is parsed, signatures verified, or the email looked up.

1. **Mode** — Worker variable `REGISTRATION_MODE`, one of:
   - `open`: today's behaviour (any signed request).
   - `invite`: the request must carry the registration token (point 3).
   - `closed`: every creation is refused.

   An unknown or missing value fails closed (treated as `closed`).
2. **Account cap** — Worker variable `MAX_ACCOUNTS` (positive integer, or `0` for no cap). In `open`
   and `invite` mode a creation is refused once the cap is reached. The check is atomic: the account
   `INSERT` is written as `INSERT … SELECT … WHERE (SELECT COUNT(*) FROM accounts) < ?`, and zero
   changed rows means refused, so two simultaneous requests cannot both take the last place.
3. **Registration token** — Worker secret `REGISTRATION_TOKEN`, at least 32 characters (a random
   base64url string generated at deployment, like `PRELOGIN_SECRET`). The client sends it as a
   top-level field `registration_token` of the create request, next to `payload` and the signatures
   (not inside the signed payload, so `CreateAccountPayload`, its signature message and the test
   vectors do not change). The server compares SHA-256 hashes of the two values in constant time.
   In `invite` mode a missing or too-short `REGISTRATION_TOKEN` fails closed. The token is a
   credential: it is never logged, never put in a URL, and clients do not store it after use.
4. **Uniform refusal** — closed mode, a reached cap, and a missing or wrong token all answer
   `403 registration_closed` with no detail. Because the gate runs before the email lookup, an
   outsider never reaches `409 email_taken`.
5. **Discovery** — `GET /v1/health` adds `registration: "open" | "invite" | "closed"` (the cap is not
   shown) so clients can show or hide an "Invitation code" field before the user starts. A client
   that receives `403 registration_closed` shows a plain message ("This server is not accepting new
   accounts") and, in `invite` mode, asks for the code.
6. **Defaults**

   | Where | `REGISTRATION_MODE` | `MAX_ACCOUNTS` |
   |-------|---------------------|----------------|
   | Cloudflare production (`cloudflare.config.ts`, `mode === "production"`) | `invite` | `1` |
   | Self-hosting (`selfhost/server.mjs`, `URKEY_REGISTRATION_MODE`, `URKEY_MAX_ACCOUNTS`) | `invite` | `1` |
   | `cf dev`, Vitest, Playwright, `cli_e2e.sh`, `apple.sh e2e/seed` | `open` | `0` |

   Self-hosting creates `registration-token` in `$URKEY_DATA` on first start (as it does for the
   prelogin secret) and never prints it; the owner reads it with
   `docker compose exec api cat /data/registration-token`. With the cap at 1, once the owner's
   account exists the token no longer matters and may be rotated or removed.
7. **Clients** — the CLI (`urk account create --registration-token` or `URKEY_REGISTRATION_TOKEN`),
   the web onboarding screen and the Apple onboarding (`OnboardingModels`, `AccountService`) pass the
   token through `client-core`/`apple-ffi` as an opaque string. Devices added later enrol through
   login and are unaffected; so are recovery and every other endpoint.

## Alternatives considered
- **First account only, no token** (`MAX_ACCOUNTS=1` alone): no client change, but whoever reaches a
  fresh deployment first takes it. Kept as a possible setting, not the default.
- **Email allowlist**: the owner's email is not secret; an attacker who knows or guesses it can still
  register it first on a fresh deployment, and it adds an enumeration hint.
- **Cloudflare Access in front of the API**: strong, but native clients and the CLI would need an
  Access service token baked into the binary or configured per device, the PWA would need an Access
  login on top of UrKey's own, and self-hosting would lose parity. Can still be added by an owner on
  top of this gate.
- **Turnstile / CAPTCHA**: stops bots, not a determined human, and adds a third-party script, which
  the web app forbids (CLAUDE.md).
- **Token inside the signed payload**: binds it to the signatures, but changes the wire schema and the
  crypto test vectors for no gain; the token is a bearer credential over TLS either way.

## Consequences
- **Security.** Outsiders can no longer create accounts or obtain a session on a production or
  self-hosted server, which removes free storage abuse and the authenticated attack surface for
  non-owners. M-1 is narrowed: only someone holding the token (or a server in `open` mode) can learn
  that an email is registered. A leaked token lets one more account in only while the cap allows it.
  The token is another value that must stay out of logs (O-13/M-2 applies to the request body as well
  as the Authorization header).
- **UX.** One extra field during first setup on a gated server, shown only when `/v1/health` says
  `invite`. Adding a family member would mean raising `MAX_ACCOUNTS`; UrKey stays single-user by
  design.
- **Maintenance.** Two variables and one secret per deployment (`docs/operations/deploy.md`,
  `selfhost.md`), a new error code in `api.md` and the shared wire fixtures, Worker tests for every
  mode, the cap race and fail-closed cases, and the token parameter in three clients. Tests and local
  tooling keep `open` so they can create many accounts.
- **Not in scope.** Rate-limit tuning, email verification, and multi-user features.
