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
export const MAX_ACCOUNTS = 1000;
export const MAX_CODES = 50;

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

const wholeNumber = (n, max, name) => {
  if (!Number.isInteger(n) || n < 1 || n > max) throw new Error(`${name} must be 1 to ${max}`);
  return n;
};

/**
 * Open codes (ADR 0027 §4a): any email, limited by the number of accounts, no end date. A code is
 * named by its id, the first 8 hex characters of its hash, because the code itself is not stored.
 */
export async function planCode(op, { id, accounts = 1, count = 1 } = {}, now = Date.now()) {
  if (op === "list") {
    return {
      statements: [
        {
          sql: `SELECT substr(c.code_hash, 1, 8) AS id, c.max_accounts, c.created_at, c.cancelled_at, COUNT(u.account_id) AS used, GROUP_CONCAT(a.email, ', ') AS emails
                FROM open_codes c LEFT JOIN open_code_uses u ON u.code_hash = c.code_hash LEFT JOIN accounts a ON a.account_id = u.account_id
                GROUP BY c.code_hash ORDER BY c.created_at DESC, id LIMIT 200`,
          params: [],
        },
      ],
    };
  }
  if (op === "cancel") {
    const wanted = String(id ?? "").toLowerCase();
    if (!/^[0-9a-f]{8}$/.test(wanted)) throw new Error("a code id is 8 characters, as shown by `code list`");
    return { statements: [{ sql: "UPDATE open_codes SET cancelled_at = ? WHERE substr(code_hash, 1, 8) = ? AND cancelled_at IS NULL", params: [now, wanted] }] };
  }
  if (op === "add") {
    wholeNumber(accounts, MAX_ACCOUNTS, "--accounts");
    wholeNumber(count, MAX_CODES, "--count");
    const codes = [];
    const statements = [];
    for (let i = 0; i < count; i++) {
      const code = newSetupCode();
      const hash = await setupCodeHash(normalizeSetupCode(code));
      codes.push({ id: hash.slice(0, 8), code });
      statements.push({ sql: "INSERT INTO open_codes (code_hash, max_accounts, created_at) VALUES (?, ?, ?)", params: [hash, accounts, now] });
    }
    return { codes, accounts, statements };
  }
  throw new Error(`unknown operation: ${op}`);
}

/** One line per open code for `code list`; never shows codes. */
export function formatCodeList(rows) {
  if (rows.length === 0) return "no open codes\n";
  const day = (t) => new Date(t).toISOString().slice(0, 10);
  return rows
    .map((r) => {
      const state = r.cancelled_at != null ? `cancelled ${day(r.cancelled_at)}` : r.used >= r.max_accounts ? "used up" : "open";
      return `${r.id}\t${r.used} of ${r.max_accounts} accounts\t${state}\t(created ${day(r.created_at)})${r.emails ? `\t${r.emails}` : ""}`;
    })
    .join("\n") + "\n";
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
