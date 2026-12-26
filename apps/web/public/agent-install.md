# Installing UrKey with an AI agent

This page is written for a coding agent that a person has asked to install UrKey. People can read it to see what the agent will do;
the same steps for people are in the [README](https://github.com/hungdohuy/urkey#installation).

UrKey is a password manager and an **alpha: test data only**. Tell the person this before you start.

## Rules for the agent

1. **Never handle secrets.** Don't ask for, read, type, store or print a master password, Secret Key, Recovery Key, Emergency Kit, setup code
   or Cloudflare token. When a step needs one, stop, give the person the command and let them run it in **their own terminal**, not through you.
2. **Never run** `urk account create`, `urk login`, `urk unlock`, `urk item`, `urk ssh`, `urk export`, `urk restore` or `urk forget`, any
   `urkey-admin … add` or `reissue`, or `scripts/deploy.sh admin … add` or `reissue`. They ask for secrets, print them or delete data. Don't use `--password-stdin` either.
3. **Don't get around a security check.** If a checksum is wrong, stop and say so. Don't remove macOS quarantine flags, don't turn off
   Gatekeeper, and don't use `sudo`.
4. **Ask first** before you install a missing tool, change a shell profile or `~/.ssh/config`, publish anything to Cloudflare, or replace an UrKey that
   is already there. Never delete an existing vault, Docker volume or `deploy.env`.
5. Say what you will run before you run it. At the end, say what you installed, where, and what the person still has to do.

## Which section

| The person wants | Section |
|------------------|---------|
| `urk` in the terminal, for a server they already use | [Terminal command](#terminal-command) |
| The Mac app, with a server or on this Mac only | [Mac app](#mac-app) |
| Their own server on this computer | [Docker](#docker) |
| Their own server on the internet | [Cloudflare](#cloudflare) |

If you can't tell, ask. A vault kept on one Mac only works with the Mac app, not with `urk`.

## The installer

`install.sh` is next to this page: take this page's address and replace `agent-install.md` with `install.sh`. In a copy of the source code it is
`apps/web/public/install.sh`; if you read this on GitHub, clone the code and use that. It installs on a Mac only, checks a checksum and needs no `sudo`. In a
terminal it asks at the end whether to open UrKey: leave that answer to the person. Download it, read it, then run it as the
section below says:

```bash
folder=$(mktemp -d)
curl -fsSL https://THE_SITE_OF_THIS_PAGE/install.sh -o "$folder/install.sh"
```

## Terminal command

Needs a Mac. On Linux `urk` is for development only, because it keeps its keys in a plain file there: say so and stop.

1. Get [the installer](#the-installer) and run it. It puts `urk` into `~/.local/bin`:

   ```bash
   sh "$folder/install.sh" urk
   ```

2. If it says that the shell doesn't look in that folder, offer to add the line it prints to `~/.zshrc`.
3. Check it: `~/.local/bin/urk --version`.
4. Ask for the address of the server's API if you don't have it, then:

   ```bash
   ~/.local/bin/urk init --server https://YOUR_SERVER
   ```

5. Hand over. The person runs **one** of these in their own terminal:

   ```bash
   urk login --email you@example.com            # they have an account
   urk account create --email you@example.com   # they have a setup code; it prints the Emergency Kit
   ```

6. When they say it worked, `urk status` shows the state without secrets.

## Mac app

Needs macOS 26 or newer (`sw_vers -productVersion`).

1. Tell the person that Apple has not notarized this alpha. macOS may not warn them about it, because the file comes through a terminal and
   not a browser. Go on only if they agree.
2. Get [the installer](#the-installer) and run it. It puts UrKey into Applications and replaces an older UrKey there; the vault stays:

   ```bash
   sh "$folder/install.sh" app
   ```

3. If it says that UrKey is open, ask the person to quit it. Don't stop it yourself.
4. The person opens UrKey. If macOS blocks it, they decide about **Open Anyway** in System Settings › Privacy & Security.
5. The person sets it up in the app: a server they were invited to, **Use my own server** with its API address, or **No server? Keep it
   on this Mac only**. They save the Emergency Kit offline. Without a server, that Mac has the only copy.

## Docker

Needs Docker with Compose v2 (`docker compose version`). Ports 8080 and 8787 must be free.

1. In a folder the person agrees to:

   ```bash
   git clone https://github.com/hungdohuy/urkey.git
   cd urkey
   docker compose up -d --build
   ```

   The first build takes several minutes. `docker compose ps` must then show both services as running.
2. Hand over. In that folder the person makes a setup code, opens <http://localhost:8080> and chooses **First time on this server? Use a setup code**:

   ```bash
   docker compose exec api urkey-admin code add --accounts 5
   ```

3. This works on one computer. For other devices follow "From other devices" in the [self-hosting guide](https://github.com/hungdohuy/urkey/blob/main/docs/operations/selfhost.md).

## Cloudflare

This puts a public server on the person's Cloudflare account. Follow the
[Cloudflare guide](https://github.com/hungdohuy/urkey/blob/main/docs/operations/deploy.md), "One-time setup", with these limits:

1. You may clone the code, run `scripts/dev.sh doctor` and `scripts/dev.sh setup`, copy `deploy.env.example` to `deploy.env`, fill in
   the ids and host names the person gives you, and run `scripts/deploy.sh check` (a dry run).
2. The person signs in to Cloudflare themself: `cd cloud/workers/api && pnpm exec cf auth login`.
3. Show the account, the host names and the commands, and wait for a clear yes before you create the database or run
   `scripts/deploy.sh migrate`, `api --first` (once only) and `app`.
4. Hand over. The person makes a setup code with `scripts/deploy.sh admin code add --accounts 5` and opens their app's address.
