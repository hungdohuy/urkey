// Admin socket for the self-hosted server (ADR 0027 §4). A Unix socket in the data directory
// (mode 0600, reachable only from inside the container), never a network port. One JSON request
// per connection: {op, email, days}, or
// {code: true, op, id, accounts, count} for open codes. Replies {ok, ...} with the new code(s); a
// code is never logged.
import { chmodSync, existsSync, unlinkSync } from "node:fs";
import { createServer } from "node:net";
import { plan, planCode } from "./invitations.mjs";

export function startAdminSocket(path, db) {
  if (existsSync(path)) unlinkSync(path);
  // allowHalfOpen: the client ends its side after the request; the reply comes after async D1 work.
  const server = createServer({ allowHalfOpen: true }, (sock) => {
    let buf = "";
    sock.setEncoding("utf8");
    const reply = (obj) => sock.end(`${JSON.stringify(obj)}\n`);
    sock.on("data", async (d) => {
      buf += d;
      if (buf.length > 4096) return reply({ ok: false, error: "request too large" });
      if (!buf.includes("\n")) return;
      try {
        const req = JSON.parse(buf);
        if (req.code === true) {
          const c = await planCode(String(req.op), { id: req.id, accounts: req.accounts, count: req.count });
          const done = await db.batch(c.statements.map((st) => db.prepare(st.sql).bind(...st.params)));
          return reply({ ok: true, rows: done[0].results, changes: done[0].meta.changes, codes: c.codes, accounts: c.accounts });
        }
        const p = await plan(String(req.op), req.email, Date.now(), req.days ?? undefined);
        if (p.check && (await db.prepare(p.check.sql).bind(...p.check.params).first())) return reply({ ok: false, error: "that email already has an account" });
        const res = await db.batch(p.statements.map((st) => db.prepare(st.sql).bind(...st.params)));
        if (req.op === "list") return reply({ ok: true, rows: res[0].results });
        if (req.op === "cancel") return reply({ ok: true, changes: res[0].meta.changes });
        reply({ ok: true, code: p.code, email: p.email, expiresAt: p.expiresAt });
      } catch (e) {
        reply({ ok: false, error: e instanceof Error && !(e instanceof SyntaxError) ? e.message : "bad request" });
      }
    });
    sock.on("error", () => {});
  });
  // Without the socket the API still serves; only `urkey-admin` is unavailable.
  server.on("error", (e) => process.stderr.write(`admin socket unavailable (${e.code ?? "error"}); urkey-admin will not work\n`));
  server.listen(path, () => chmodSync(path, 0o600));
  return server;
}
