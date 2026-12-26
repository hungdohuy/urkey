# Deploying urkey to Cloudflare (owner runbook)

Status: **live since 2026-12-25** on the owner's account (test data only: real credentials must not be stored
before M2). The addresses and ids are not in this public repository; they are in the git-ignored `deploy.env`.

`scripts/dev.sh check` (and CI, when it is run on demand) runs `cf deploy --dry-run` for both Workers with placeholder
addresses; no credentials are needed for that.

## What gets deployed

| Worker | Directory | Host (example) | Contents |
|--------|-----------|----------------|----------|
| `urkey-api` | `cloud/workers/api` | `api.<your-domain>` | API + D1 (`urkey`), daily retention job (04:17 UTC) |
| `urkey-app` | `apps/web` | `app.<your-domain>` | Static assets only; `_headers` with strict CSP and Trusted Types, `sw.js`, `release.json` |

Separate hosts are required (R-SEC-13). The app's CSP `connect-src` allows only the API origin.

## One-time setup

1. **Login:** `cd cloud/workers/api && pnpm exec cf auth login` (the owner does this; `cf auth whoami` lists the accounts).
2. **Database:** `CLOUDFLARE_ACCOUNT_ID=<id> pnpm exec cf d1 create --name urkey`.
3. **Settings:** copy `deploy.env.example` to `deploy.env` and fill in the account id, the D1 id and two hostnames on a zone of that
   account. Logins are signed for the API origin, so choose it for good: a change means signing in again on every device.
4. **First deploy:**
   ```bash
   scripts/deploy.sh check          # dry run of both Workers with your settings
   scripts/deploy.sh migrate
   scripts/deploy.sh api --first    # also creates PRELOGIN_SECRET (T-11); never printed or kept
   scripts/deploy.sh app
   ```
   Use `--first` once only: a new secret changes the fake answers for unknown emails. The custom domains are created by
   the deploy; `workers.dev` and preview addresses are off. A name you looked up before it existed can stay unknown to your
   computer for up to 30 minutes.
5. **Users (no sign-up, ADR 0027 §4):**
   ```bash
   scripts/deploy.sh admin user add you@example.com     # prints a one-time setup code
   ```
   It runs `cf d1 query` with your Cloudflare login (only the code's hash is sent). In UrKey choose **Sign in**, then **Use a
   setup code**. `user list`, `user reissue <email>` and `user cancel <email>` work the same way.
   To hand out codes before you know the emails: `scripts/deploy.sh admin code add --count 5` (each for one account; `--accounts N`
   for more). They have no end date: see them with `admin code list`, stop one with `admin code cancel <id>`.
6. **Recommended (on for the owner's zone since 2026-12-25):** turn on *SSL/TLS › Edge Certificates › Always Use HTTPS* for the zone. Without it both hosts also answer plain
   `http`. UrKey's own clients never use it and the app sends HSTS, but a first visit typed as `http://` is not redirected. The
   setting covers the whole zone, so check your other sites first.

## Each release

```bash
scripts/deploy.sh check && scripts/deploy.sh migrate && scripts/deploy.sh api
scripts/deploy.sh app        # builds for your API origin and prints the release hash
```

After deploying the app:
- Publish the `hash` from `apps/web/.cloudflare/output/v1/workers/default/assets/release.json`,
  e.g. in the release notes of the commit (R-SEC-11). Anyone can rebuild the same commit and
  compare it. Two builds of the same commit give the same hash (checked in CI).
- For a few seconds after a deployment Cloudflare serves a mix of old and new files. A missing file is a `404`, and a release
  that is not complete is not installed; the browser tries again on a later visit. A first visit in that moment can show an
  empty page: reload.
- A browser without a vault gets the new landing page by itself on its next visit (after one reload).
- On each device with a vault, Settings › About shows the installed release hash. A new release waits behind
  the "Update now" banner until you approve it (R-SEC-12). Before approving, compare the hash
  with the one you published.
- The page must be served unchanged: Cloudflare's automatic Web Analytics is kept out by `Cache-Control: no-transform`
  (`vite.config.ts`). If the browser console ever shows `cloudflareinsights.com`, that header is missing.
- Check `<your API origin>/v1/health` and the response headers of the app (`cf` does not
  rewrite `_headers`).

## Rollback

Redeploy the previous commit with the same commands. Clients pinned to a release keep running
it until the user approves the change. The database schema is forward-only. Never roll back a
migration on a database with data; write a new migration instead.
