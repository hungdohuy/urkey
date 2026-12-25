/** Sign-in must not tell whether an account exists (crypto §10, T-17). */
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { concat, decode, encode } from "../src/b64";
import { messages, random } from "../src/crypto";
import { api, challenge, createAccount, deviceInfo, newKey, ORIGIN, type Key } from "./helpers";

const hex = (s: string) => Uint8Array.from(s.match(/../g) ?? [], (b) => parseInt(b, 16));

/** RFC 8032 §7.1 test 1: the published key pair whose public half stands in for a missing account. */
async function standInKey(): Promise<Key> {
  const pkcs8 = concat(hex("302e020100300506032b657004220420"), hex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"));
  const sk = await crypto.subtle.importKey("pkcs8", pkcs8, { name: "Ed25519" }, false, ["sign"]);
  return { pk: hex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"), sign: async (m) => new Uint8Array(await crypto.subtle.sign("Ed25519", sk, m)) };
}

const FLOWS = [
  { purpose: "login", path: "/v1/auth/login", field: "sig_account" },
  { purpose: "recovery", path: "/v1/auth/recovery", field: "sig_recovery" },
] as const;

/** One request with a valid device signature; `sig` makes the account or recovery signature field. */
async function attempt(flow: (typeof FLOWS)[number], accountId: Uint8Array, sig: (msg: Uint8Array) => unknown) {
  const device = await newKey();
  const deviceId = random(16);
  const ch = await challenge(accountId, flow.purpose);
  const msg = flow.purpose === "login" ? messages.login(accountId, ch.nonce, deviceId, device.pk, ORIGIN) : messages.recovery(accountId, ch.nonce, device.pk, ORIGIN);
  const body = { account_id: encode(accountId), challenge_id: ch.id, device: deviceInfo(deviceId, device), [flow.field]: await sig(msg), sig_device: encode(await device.sign(msg)) };
  const verify = vi.spyOn(crypto.subtle, "verify");
  // An address of its own, so the per-IP limits do not end the test early.
  const res = await api(flow.path, { body, headers: { "cf-connecting-ip": encode(random(8)) } });
  const keys = verify.mock.calls.length;
  const results = await Promise.all(verify.mock.results.map((r) => r.value as Promise<boolean>));
  verify.mockRestore();
  return { status: res.status, body: res.body, verifications: keys, results };
}

/** The account id a caller gets for an email nobody uses. */
async function fakeAccountId(): Promise<Uint8Array> {
  const r = await api("/v1/auth/prelogin", { body: { email: `nobody-${encode(random(6))}@example.test` } });
  return decode(r.body["account_id"]) ?? new Uint8Array();
}

afterEach(() => vi.restoreAllMocks());

describe.each(FLOWS)("$purpose for an unknown account", (flow) => {
  let knownId: Uint8Array;
  beforeAll(async () => {
    knownId = (await createAccount()).accountId;
  });

  it.each([
    ["wrong but well-formed", async (msg: Uint8Array) => encode(await (await newKey()).sign(msg))],
    ["random", () => encode(random(64))],
    ["missing", () => undefined],
    ["too short", () => encode(random(63))],
    ["not base64url", () => "***"],
  ])("answers a %s signature exactly like a known account, after the same verifications", async (_name, sig) => {
    const known = await attempt(flow, knownId, sig);
    const unknown = await attempt(flow, await fakeAccountId(), sig);
    expect([400, 401]).toContain(known.status);
    expect(unknown).toEqual(known);
  });

  it("verifies both signatures", async () => {
    const r = await attempt(flow, await fakeAccountId(), () => encode(random(64)));
    expect(r.status).toBe(401);
    expect(r.results).toEqual([false, true]);
  });

  it("refuses even a valid signature by the stand-in key", async () => {
    const key = await standInKey();
    const r = await attempt(flow, await fakeAccountId(), async (msg) => encode(await key.sign(msg)));
    expect(r.results).toEqual([true, true]); // the stand-in is a real key, so the work is real
    expect(r.status).toBe(401);
  });
});
