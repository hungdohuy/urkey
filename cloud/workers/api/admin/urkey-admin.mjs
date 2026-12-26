#!/usr/bin/env node
// urkey-admin: create users on an UrKey server (ADR 0027 §4). Servers have no sign-up; the
// administrator invites an email and hands the printed one-time setup code to the user, whose
// first device then makes the account's keys. The code is printed once and never logged.
//
//   urkey-admin user add <email> [--days N]       invite (refuses an email that has an account)
//   urkey-admin user reissue <email> [--days N]   new code; the old unused one stops working
//   urkey-admin user cancel <email>               withdraw an unused invitation
//   urkey-admin user list                         invitations and their state (no codes)
//   urkey-admin code add [--accounts N] [--count M]   M open codes for any email, each good for N accounts
//   urkey-admin code cancel <id>                  stop an open code; accounts made with it stay
//   urkey-admin code list                         open codes, their use and who used them (no codes)
//
// Where it runs:
//   self-hosted (default): inside the API container, through the server's admin socket
//     docker compose exec api urkey-admin user add you@example.com
//     (socket: $URKEY_DATA/admin.sock, or --socket <path>)
//   own Cloudflare deployment: --cloudflare <database-id> runs the same SQL on the remote D1 with
//     `cf d1 query` and your Cloudflare login (owner only). --dry-run shows the request instead.
import { spawnSync } from "node:child_process";
import { connect } from "node:net";
import { join } from "node:path";
import { formatCodeList, formatList, plan, planCode } from "./invitations.mjs";

const out = (s) => process.stdout.write(s);
const fail = (msg) => {
  process.stderr.write(`urkey-admin: ${msg}\n`);
  process.exit(1);
};

function parseArgs(argv) {
  const a = { positional: [], days: undefined, accounts: undefined, count: undefined, socket: undefined, cloudflare: undefined, dryRun: false };
  for (let i = 0; i < argv.length; i++) {
    const v = argv[i];
    if (v === "--days") a.days = Number(argv[++i]);
    else if (v === "--accounts") a.accounts = Number(argv[++i]);
    else if (v === "--count") a.count = Number(argv[++i]);
    else if (v === "--socket") a.socket = argv[++i];
    else if (v === "--cloudflare") a.cloudflare = argv[++i];
    else if (v === "--dry-run") a.dryRun = true;
    else if (v === "-h" || v === "--help") a.help = true;
    else if (v.startsWith("--")) fail(`unknown option ${v}`);
    else a.positional.push(v);
  }
  return a;
}

const USAGE = `usage: urkey-admin user add|reissue <email> [--days N]
       urkey-admin user cancel <email>
       urkey-admin user list
       urkey-admin code add [--accounts N] [--count M]
       urkey-admin code cancel <id>
       urkey-admin code list
options: --socket <path> (self-hosted, default $URKEY_DATA/admin.sock)
         --cloudflare <d1-database-id> [--dry-run] (own Cloudflare deployment)
`;

function printResult(op, r) {
  if (op === "list") return out(formatList(r.rows ?? []));
  if (op === "cancel") return out(r.changes > 0 ? "invitation withdrawn\n" : "no unused invitation for that email\n");
  out(
    `Setup code for ${r.email} (valid until ${new Date(r.expiresAt).toISOString().slice(0, 16).replace("T", " ")} UTC):\n\n` +
      `    ${r.code}\n\n` +
      "Give it to the user privately. In UrKey they choose Sign in, then \"Use a setup code\".\n" +
      "It works once, only for this email, and is not stored on the server.\n",
  );
}

function printCodeResult(op, r) {
  if (op === "list") return out(formatCodeList(r.rows ?? []));
  if (op === "cancel") return out(r.changes > 0 ? "code cancelled\n" : "no open code with that id\n");
  const each = r.accounts === 1 ? "1 account" : `${r.accounts} accounts`;
  out(
    `${r.codes.length} open setup code${r.codes.length === 1 ? "" : "s"}, each for ${each}, any email, no end date:\n\n` +
      r.codes.map((c) => `    ${c.code}    (id ${c.id})\n`).join("") +
      "\nAnyone who has a code can use it, so send it privately. In UrKey they choose \"Use a setup code\".\n" +
      "Codes are not stored on the server and cannot be shown again. Stop one with: code cancel <id>\n",
  );
}

// ---- self-hosted: the server holds the D1 binding; we send one JSON request on its socket.
function viaSocket(path, request) {
  return new Promise((resolve, reject) => {
    const s = connect(path);
    let buf = "";
    s.setEncoding("utf8");
    s.on("connect", () => s.end(`${JSON.stringify(request)}\n`));
    s.on("data", (d) => (buf += d));
    s.on("end", () => {
      try {
        resolve(JSON.parse(buf));
      } catch {
        reject(new Error("unexpected answer from the server"));
      }
    });
    s.on("error", (e) =>
      reject(new Error(e.code === "ENOENT" || e.code === "ECONNREFUSED" ? `no UrKey server is listening on ${path} (run this inside the API container)` : e.code ?? "socket error")),
    );
  });
}

// ---- own Cloudflare: run the planned statements with `cf d1 query --batch`.
function cfQuery(databaseId, statements, dryRun) {
  const batch = JSON.stringify(statements.map((st) => ({ sql: st.sql, params: st.params.map(String) })));
  const args = ["exec", "cf", "d1", "query", databaseId, "--batch", batch, ...(dryRun ? ["--dry-run"] : [])];
  const r = spawnSync("pnpm", args, { encoding: "utf8", env: { ...process.env, CF_SEND_TELEMETRY: "false" } });
  if (r.status !== 0) throw new Error(`cf d1 query failed:\n${(r.stderr || r.stdout).trim()}`);
  if (dryRun) {
    out(r.stdout);
    return null;
  }
  const parsed = JSON.parse(r.stdout);
  const list = Array.isArray(parsed) ? parsed : (parsed.result ?? []);
  return list.map((x) => ({ rows: x.results ?? [], changes: x.meta?.changes ?? 0 }));
}

async function viaCloudflare(databaseId, op, email, days, dryRun) {
  if (!/^[0-9a-f-]{36}$/i.test(databaseId)) fail("--cloudflare needs the D1 database id (a UUID)");
  const p = await plan(op, email, Date.now(), days);
  if (p.check && !dryRun) {
    const [c] = cfQuery(databaseId, [p.check], false);
    if (c.rows.length > 0) fail("that email already has an account");
  }
  const res = cfQuery(databaseId, p.statements, dryRun);
  if (res === null) return; // dry run: request shown, nothing created (the code is not printed)
  if (op === "list") return printResult(op, { rows: res[0].rows });
  if (op === "cancel") return printResult(op, { changes: res[0].changes });
  printResult(op, p);
}

async function codeCommand(a, op, id) {
  const options = { id, accounts: a.accounts, count: a.count };
  if (a.cloudflare === undefined) {
    const r = await viaSocket(socketPath(a), { code: true, op, ...options });
    if (!r.ok) fail(r.error ?? "failed");
    return printCodeResult(op, r);
  }
  if (!/^[0-9a-f-]{36}$/i.test(a.cloudflare)) fail("--cloudflare needs the D1 database id (a UUID)");
  const p = await planCode(op, options);
  const res = cfQuery(a.cloudflare, p.statements, a.dryRun);
  if (res !== null) printCodeResult(op, { ...res[0], codes: p.codes, accounts: p.accounts });
}

const socketPath = (a) => a.socket ?? (process.env.URKEY_ADMIN_SOCKET || join(process.env.URKEY_DATA || "/data", "admin.sock"));

async function main() {
  const a = parseArgs(process.argv.slice(2));
  const [noun, op, email] = a.positional;
  if (!a.help && noun === "code" && ["add", "cancel", "list"].includes(op ?? "")) return codeCommand(a, op, email);
  if (a.help || noun !== "user" || !["add", "reissue", "cancel", "list"].includes(op ?? "")) {
    out(USAGE);
    process.exit(a.help ? 0 : 2);
  }
  if (op !== "list" && email === undefined) fail("an email address is required");
  const days = a.days ?? undefined;
  if (a.cloudflare !== undefined) return viaCloudflare(a.cloudflare, op, email, days, a.dryRun);
  const r = await viaSocket(socketPath(a), { op, email, days });
  if (!r.ok) fail(r.error ?? "failed");
  printResult(op, r);
}

main().catch((e) => fail(e instanceof Error ? e.message : "failed"));
