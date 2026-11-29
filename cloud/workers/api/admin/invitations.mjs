// Invitations for admin-created users (ADR 0027 §4). Plain JavaScript with Web Crypto only, so
// the same module runs in Node (urkey-admin, self-host server) and in the Workers test runtime,
// where a test checks it against src/setup-code.ts.
//
// A setup code is 128 random bits as 26 base32 characters (RFC 4648 alphabet), shown in groups
// of five. Only SHA-256 (hex) of the normalized code is stored. The code is printed once and
// never logged.

const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
export const DAY_MS = 24 * 60 * 60 * 1000;
export const DEFAULT_TTL_DAYS = 7;

/** A new setup code in display form, e.g. `ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z`. */
export function newSetupCode() {
  const bytes = crypto.getRandomValues(new Uint8Array(17)); // 136 bits; 130 are used
  let bits = 0n;
  for (const b of bytes) bits = (bits << 8n) | BigInt(b);
  let out = "";
  for (let i = 0; i < 26; i++) {
    out += ALPHABET[Number(bits & 31n)];
    bits >>= 5n;
  }
  return out.match(/.{1,5}/g).join("-");
}

/** Same rule as the Worker: drop spaces and dashes, upper-case; `null` if malformed. */
export function normalizeSetupCode(input) {
  if (typeof input !== "string" || input.length > 64) return null;
  const c = input.replace(/[\s-]/g, "").toUpperCase();
  return /^[A-Z2-7]{26}$/.test(c) ? c : null;
}

export async function setupCodeHash(normalized) {
  const h = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(normalized)));
  return Array.from(h, (b) => b.toString(16).padStart(2, "0")).join("");
}

/** Same rule as the Worker's `normalizeEmail`; throws on an invalid address. */
export function normalizeEmail(email) {
  const e = String(email ?? "").trim().toLowerCase();
  if (e.length < 3 || e.length > 254 || !/^[^\s@]+@[^\s@]+$/.test(e)) throw new Error("not a valid email address");
  return e;
}

/**
 * The statements behind each admin operation, as `{ sql, params }` lists, so the self-host server
 * (Miniflare D1) and `cf d1 query` (Cloudflare D1) run exactly the same SQL.
 * `add` and `reissue` both replace any unused invitation for the email.
 */
export async function plan(op, email, now = Date.now(), ttlDays = DEFAULT_TTL_DAYS) {
  if (op === "list") {
    return { statements: [{ sql: "SELECT email, created_at, expires_at, used_at FROM invitations ORDER BY created_at DESC LIMIT 200", params: [] }] };
  }
  const e = normalizeEmail(email);
  if (op === "cancel") {
    return { statements: [{ sql: "DELETE FROM invitations WHERE email = ? AND used_at IS NULL", params: [e] }] };
  }
  if (op === "add" || op === "reissue") {
    if (!Number.isInteger(ttlDays) || ttlDays < 1 || ttlDays > 90) throw new Error("--days must be 1 to 90");
    const code = newSetupCode();
    const hash = await setupCodeHash(normalizeSetupCode(code));
    return {
      code,
      email: e,
      expiresAt: now + ttlDays * DAY_MS,
      statements: [
        { sql: "DELETE FROM invitations WHERE email = ? AND used_at IS NULL", params: [e] },
        { sql: "INSERT INTO invitations (code_hash, email, created_at, expires_at) VALUES (?, ?, ?, ?)", params: [hash, e, now, now + ttlDays * DAY_MS] },
      ],
      // `add` refuses an email that already has an account; checked before running the statements.
      check: op === "add" ? { sql: "SELECT 1 AS taken FROM accounts WHERE email = ?", params: [e] } : null,
    };
  }
  throw new Error(`unknown operation: ${op}`);
}

/** One line per invitation for `list`; never shows codes (they are not stored). */
export function formatList(rows, now = Date.now()) {
  if (rows.length === 0) return "no invitations\n";
  const day = (t) => new Date(t).toISOString().slice(0, 10);
  return rows
    .map((r) => {
      const state = r.used_at != null ? `used ${day(r.used_at)}` : r.expires_at < now ? `expired ${day(r.expires_at)}` : `open until ${day(r.expires_at)}`;
      return `${r.email}\t${state}\t(created ${day(r.created_at)})`;
    })
    .join("\n") + "\n";
}
