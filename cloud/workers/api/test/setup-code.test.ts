/** Admin-created users with setup codes (ADR 0027 §4; R-STO-2, R-STO-4). */
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { encode } from "../src/b64";
import { random } from "../src/crypto";
import { cleanup, route } from "../src/index";
import { accountCreationMode, normalizeSetupCode, setupCodeHash } from "../src/setup-code";
import { createRequest, ORIGIN } from "./helpers";
// The admin tool's implementation of the same rules (plain JS, shipped with self-hosting).
import { formatCodeList, newSetupCode, planCode, normalizeEmail as adminEmail, normalizeSetupCode as adminNormalize, setupCodeHash as adminHash } from "../admin/invitations.mjs";

const gated = { ...env, ACCOUNT_CREATION: "setup_code" };
const DAY = 24 * 60 * 60 * 1000;

async function invite(email: string, opts: { expiresAt?: number } = {}): Promise<string> {
  const code = newSetupCode();
  const now = Date.now();
  await env.DB.prepare("INSERT INTO invitations (code_hash, email, created_at, expires_at) VALUES (?, ?, ?, ?)")
    .bind(await setupCodeHash(normalizeSetupCode(code) ?? ""), email, now, opts.expiresAt ?? now + 7 * DAY)
    .run();
  return code;
}

async function create(body: unknown, e: typeof env = gated) {
  const res = await route(new Request(`${ORIGIN}/v1/accounts`, { method: "POST", headers: { "content-type": "application/json", "cf-connecting-ip": `t-${encode(random(8))}` }, body: JSON.stringify(body) }), e);
  const text = await res.text();
  return { status: res.status, body: JSON.parse(text) as Record<string, unknown> };
}

const email = () => `s${encode(random(6)).toLowerCase()}@example.test`;

describe("setup codes", () => {
  it("creates the account with a valid code, exactly once", async () => {
    const e = email();
    const code = await invite(e);
    const first = await create((await createRequest(e, { setup_code: code })).body);
    expect(first.status).toBe(201);
    expect(typeof first.body["session_token"]).toBe("string");
    // The same code again (another key set) is refused like any bad code.
    const again = await create((await createRequest(e, { setup_code: code })).body);
    expect(again).toEqual({ status: 403, body: { error: "registration_closed" } });
    const row = await env.DB.prepare("SELECT used_at, account_id FROM invitations WHERE email = ?").bind(e).first<{ used_at: number | null }>();
    expect(row?.used_at).not.toBeNull();
  });

  it("accepts the code in display form (groups, lower case)", async () => {
    const e = email();
    const code = await invite(e);
    const display = code.toLowerCase().replace(/(.{5})/g, "$1-");
    expect((await create((await createRequest(e, { setup_code: display })).body)).status).toBe(201);
  });

  it("refuses a missing, malformed, unknown, expired or other-email code with the same answer", async () => {
    const e = email();
    const expired = await invite(e, { expiresAt: Date.now() - 1 });
    const other = await invite(email());
    const cases: unknown[] = [undefined, "", "not a code", 42, newSetupCode(), expired, other];
    for (const setup_code of cases) {
      const res = await create((await createRequest(e, setup_code === undefined ? {} : { setup_code })).body);
      expect(res).toEqual({ status: 403, body: { error: "registration_closed" } });
    }
    expect(await env.DB.prepare("SELECT 1 FROM accounts WHERE email = ?").bind(e).first()).toBeNull();
  });

  it("never reveals a registered email without a code (closes M-1 for outsiders)", async () => {
    const e = email();
    const code = await invite(e);
    expect((await create((await createRequest(e, { setup_code: code })).body)).status).toBe(201);
    const probe = await create((await createRequest(e)).body);
    expect(probe).toEqual({ status: 403, body: { error: "registration_closed" } });
  });

  it("refuses before looking at the payload", async () => {
    expect(await create({ payload: "!!", sig_account: "x", sig_device: "y" })).toEqual({ status: 403, body: { error: "registration_closed" } });
  });

  it("lets only one of two simultaneous uses of a code win", async () => {
    const e = email();
    const code = await invite(e);
    const [a, b] = await Promise.all([create((await createRequest(e, { setup_code: code })).body), create((await createRequest(e, { setup_code: code })).body)]);
    // The loser sees the used code (403) or, if the winner already committed, the taken email (409).
    expect([a.status, b.status].filter((x) => x === 201)).toHaveLength(1);
    expect([403, 409]).toContain(a.status === 201 ? b.status : a.status);
    const n = await env.DB.prepare("SELECT COUNT(*) AS n FROM accounts WHERE email = ?").bind(e).first<{ n: number }>();
    expect(n?.n).toBe(1);
  });

  it("does not consume the code when the account cannot be created", async () => {
    const e = email();
    const code = await invite(e);
    // A bad signature fails before the claim.
    const bad = (await createRequest(e, { setup_code: code })).body;
    expect((await create({ ...bad, sig_device: bad.sig_account })).status).toBe(401);
    expect((await create((await createRequest(e, { setup_code: code })).body)).status).toBe(201);
  });

  it("is the mode for anything but an explicit `open` and is reported by /v1/health", async () => {
    expect(accountCreationMode(undefined)).toBe("setup_code");
    expect(accountCreationMode("OPEN")).toBe("setup_code");
    expect(accountCreationMode("open")).toBe("open");
    const res = await route(new Request(`${ORIGIN}/v1/health`), gated);
    const health: Record<string, unknown> = await res.json();
    expect(health["account_creation"]).toBe("setup_code");
    const noVar = { ...env, ACCOUNT_CREATION: "anything else" };
    expect((await create((await createRequest(email())).body, noVar)).status).toBe(403);
  });

  it("matches the admin tool's code format, normalization and hash", async () => {
    for (let i = 0; i < 20; i++) {
      const code = newSetupCode();
      expect(code).toMatch(/^[A-Z2-7]{5}(-[A-Z2-7]{5}){4}-[A-Z2-7]$/);
      const n = normalizeSetupCode(code);
      expect(n).toBe(adminNormalize(code));
      expect(await setupCodeHash(n ?? "")).toBe(await adminHash(n));
    }
    expect(adminNormalize("bad")).toBeNull();
    expect(adminEmail("  Me@Example.TEST ")).toBe("me@example.test");
  });

  it("removes long-expired unused invitations in the retention job", async () => {
    const e = email();
    await invite(e, { expiresAt: Date.now() - 91 * DAY });
    await cleanup(env, Date.now());
    expect(await env.DB.prepare("SELECT 1 FROM invitations WHERE email = ?").bind(e).first()).toBeNull();
  });
});

describe("open codes, limited by the number of accounts (ADR 0027 §4a)", () => {
  const run = async (p: { statements: { sql: string; params: (string | number)[] }[] }) =>
    // Strings, as `cf d1 query` sends them.
    env.DB.batch(p.statements.map((st) => env.DB.prepare(st.sql).bind(...st.params.map(String))));
  const openCode = async (accounts?: number) => {
    const p = await planCode("add", { accounts });
    await run(p);
    const [made] = p.codes ?? [];
    if (made === undefined) throw new Error("no code");
    return made;
  };
  const listed = async (id: string) => {
    const [res] = await run(await planCode("list"));
    return formatCodeList((res?.results ?? []) as Parameters<typeof formatCodeList>[0]).split("\n").find((l) => l.startsWith(id));
  };
  const closed = { status: 403, body: { error: "registration_closed" } };

  it("works with any email, once by default", async () => {
    const { code, id } = await openCode();
    const e = email();
    expect((await create((await createRequest(e, { setup_code: code.toLowerCase() })).body)).status).toBe(201);
    expect(await create((await createRequest(email(), { setup_code: code })).body)).toEqual(closed);
    expect(await listed(id)).toMatch(new RegExp(`1 of 1 accounts\tused up.*${e}`));
  });

  it("stops at its number of accounts, also when they arrive together", async () => {
    const { code, id } = await openCode(3);
    const bodies = await Promise.all(Array.from({ length: 6 }, () => createRequest(email(), { setup_code: code })));
    const results = await Promise.all(bodies.map((b) => create(b.body)));
    expect(results.filter((r) => r.status === 201)).toHaveLength(3);
    for (const r of results.filter((x) => x.status !== 201)) expect(r).toEqual(closed);
    expect(await listed(id)).toContain("3 of 3 accounts\tused up");
    const stray = await env.DB.prepare("SELECT COUNT(*) AS n FROM devices WHERE account_id NOT IN (SELECT account_id FROM accounts)").first<{ n: number }>();
    expect(stray?.n).toBe(0);
  });

  it("is not used up by a failed attempt, such as an email that is taken or a bad signature", async () => {
    const taken = email();
    expect((await create((await createRequest(taken, { setup_code: await invite(taken) })).body)).status).toBe(201);
    const { code, id } = await openCode();
    expect((await create((await createRequest(taken, { setup_code: code })).body)).status).toBe(409);
    const bad = (await createRequest(email(), { setup_code: code })).body;
    expect((await create({ ...bad, sig_device: bad.sig_account })).status).toBe(401);
    expect(await listed(id)).toContain("0 of 1 accounts\topen");
    expect((await create((await createRequest(email(), { setup_code: code })).body)).status).toBe(201);
  });

  it("stops when cancelled, and never stores the code", async () => {
    const { code, id } = await openCode(5);
    expect((await create((await createRequest(email(), { setup_code: code })).body)).status).toBe(201);
    await run(await planCode("cancel", { id }));
    expect(await create((await createRequest(email(), { setup_code: code })).body)).toEqual(closed);
    expect(await listed(id)).toContain("1 of 5 accounts\tcancelled");
    const rows = await env.DB.prepare("SELECT * FROM open_codes").all();
    expect(JSON.stringify(rows.results)).not.toContain(normalizeSetupCode(code));
  });

  it("refuses wrong numbers and ids in the admin tool", async () => {
    for (const accounts of [0, -1, 1.5, 1001, Number.NaN]) await expect(planCode("add", { accounts })).rejects.toThrow("--accounts");
    await expect(planCode("add", { count: 51 })).rejects.toThrow("--count");
    await expect(planCode("cancel", { id: "%" })).rejects.toThrow("code id");
    expect((await planCode("add", { count: 5 })).codes).toHaveLength(5);
  });
});
