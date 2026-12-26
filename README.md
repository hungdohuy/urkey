<h1 align="center">UrKey</h1>

<p align="center">
  <strong>A local-first password manager that encrypts everything on your device.</strong><br>
  Passwords, one-time codes, SSH keys and notes, on the web, Mac, iPhone and in the terminal.
</p>

<p align="center">
  <a href="#features">Features</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#security">Security</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="#development">Development</a>
</p>

<p align="center">
  <img src="docs/assets/iphone-vault.png" width="230" alt="The vault on iPhone: a list of logins and notes">
  <img src="docs/assets/iphone-login.png" width="230" alt="An open login with its password hidden">
  <img src="docs/assets/iphone-generator.png" width="230" alt="The password generator">
</p>

> [!WARNING]
> **UrKey is an alpha (0.1.2). Use test data only.** All features below are built and tested, but no independent
> security review has happened yet. Don't store real passwords until it has. Follow the state in [`PROGRESS.md`](PROGRESS.md).

## What is UrKey?

UrKey keeps your vault encrypted on your own devices and works offline. If you want sync, a server passes encrypted data
between your devices. It never gets your master password, your keys or anything readable from your vault.

You choose where the vault lives:

| Option | You need | Works with |
|--------|----------|------------|
| **Your own server with Docker** | Docker | Web, Mac, iPhone, terminal |
| **Your own Cloudflare account** | A Cloudflare account and a domain | Web, Mac, iPhone, terminal |
| **This Mac only**: no server, no account, no sync | The Mac app | Mac |

## Features

**Vault**
- Logins, secure notes and SSH keys, with your own fields, tags, favorites and search
- Password and passphrase generator
- One-time codes (TOTP) with a countdown
- Encrypted export and restore

**Sync and devices**
- Edit offline and sync later; if two edits clash, both versions are kept
- See your devices and remove them
- Change your password, Secret Key, Recovery Key or vault key at any time

**Mac**
- Unlock with Touch ID, search and copy from the menu bar
- SSH agent for `ssh` and `git` that asks before a key is used, with apps you can pre-approve
- Copied passwords clear after 30 seconds

**iPhone**
- Unlock with Face ID or Touch ID
- AutoFill for passwords and one-time codes
- Scan QR codes to add one-time codes

**Terminal**
- `urk` finds and copies items, exports the vault and runs an SSH agent

**Your server**
- Stores only data it can't read
- No public sign-up: you hand out setup codes, for one email or for a number of accounts
- No analytics, trackers or ads

## Installation

The Mac app has a [ready-made download](#mac-app). Everything else is built from source, so first get the code:

```bash
git clone https://github.com/hungdohuy/urkey.git
cd urkey
```

### Server and web app with Docker

You need Docker with Compose v2. The first build takes several minutes.

1. Start the server and the web app:

   ```bash
   docker compose up -d --build
   ```

2. Invite yourself. This prints a one-time setup code:

   ```bash
   docker compose exec api urkey-admin user add you@example.com
   ```

3. Open <http://localhost:8080> and choose **First time on this server? Use a setup code**.
4. Choose a master password and save your **Emergency Kit** offline. Nobody can reset your password for you.

This works on the same computer only. To use other devices you need HTTPS: see the
[self-hosting guide](docs/operations/selfhost.md), which also covers backups and updates.

### Server and web app on Cloudflare

You need a Cloudflare account with a domain on it, and the [development tools](#requirements). The included script deploys the
API, the database and the web app to your account. Follow the [Cloudflare guide](docs/operations/deploy.md).

### Mac app

You need macOS 26 or newer. Download `UrKey-0.1.2.dmg` and `SHA256SUMS` from the
[0.1.2 release](https://github.com/hungdohuy/urkey/releases/tag/v0.1.2) into the same folder, and check the file there:

```bash
shasum -a 256 -c SHA256SUMS
```

Open the DMG and drag UrKey to Applications. This alpha is not notarized by Apple, so macOS blocks it the first time you open it.
If the checksum matched, go to System Settings › Privacy & Security and choose **Open Anyway**.

To use it without a server, choose **No server? Keep it on this Mac only** on the first screen. That Mac then has the only copy
of your vault, so export an encrypted copy to another disk. The download is built for the server of this project's owner, which
is by invitation. For your own server, turn on **Use my own server** when you sign in or set up your account, and enter its API
address (`http://localhost:8787` for the Docker setup above). This build has no Touch ID unlock. [More about the download](docs/operations/release.md).

**From source:** you need the full Xcode app (tested with 27.1) and [Rust](https://rustup.rs).

```bash
scripts/apple.sh app
open target/apple/DerivedData-Urkey/Build/Products/Debug/Urkey.app
```

For another server or Touch ID, make a [signed build](docs/operations/alpha.md#signed-mac-build). A free Apple account is enough,
but the app must then be built again every 7 days.

### iPhone app

`scripts/apple.sh ios` builds and tests the app on an iPhone simulator (iOS 26). To run it on your own iPhone, set your team in
`apps/apple/Config/Local.xcconfig` (copy the example file next to it) and run it from Xcode. AutoFill on a real iPhone needs the
paid Apple Developer Program.

### Command line

You need [Rust](https://rustup.rs). `urk` works with a server, not with a vault kept on one Mac only.

```bash
cargo install --path crates/cli --locked
urk init --server http://localhost:8787
urk login --email you@example.com
```

For a new account, run `urk account create --email you@example.com` instead of `urk login`; it asks for your setup code. Then:

```bash
urk item list                 # what is in the vault
urk item copy "Example"       # copy a password; cleared after 30 s
urk agent install             # macOS: run the SSH agent and show the SSH settings
urk unlock                    # load your SSH keys into the agent
```

## Security

- **Two secrets open your vault:** your master password and a random Secret Key that never reaches the server.
- **Encryption happens on your device:** Argon2id and HKDF for keys, XChaCha20-Poly1305 for data, from the
  [RustCrypto](https://github.com/RustCrypto) libraries. UrKey has no encryption algorithms of its own.
- **The server can still see some things:** your email address, your devices, the number and rough size of your items, when you
  sync, and your IP address.
- **Quantum computers:** data copied today can't be decrypted later by breaking public-key encryption, because the vault doesn't
  use any. Signing in is not post-quantum safe yet.
- **If you lose both your master password and your Recovery Key, nobody can open your vault.**

Read the [threat model](docs/security/threat-model.md), the [cryptographic design](docs/security/cryptographic-design.md) and
[how recovery works](docs/security/recovery.md).

## Documentation

| Topic | Where |
|-------|-------|
| Overview of the system | [`docs/architecture/overview.md`](docs/architecture/overview.md) |
| Sync and conflicts | [`docs/architecture/sync.md`](docs/architecture/sync.md) |
| Server API | [`docs/architecture/api.md`](docs/architecture/api.md) |
| Decisions and their reasons | [`docs/decisions/`](docs/decisions/) |
| Requirements and roadmap | [`docs/requirements/`](docs/requirements/), [`docs/roadmap.md`](docs/roadmap.md) |
| Screens and design | [`docs/ux/`](docs/ux/) |
| Current state | [`PROGRESS.md`](PROGRESS.md) |

## Development

### Requirements

- [Rust](https://rustup.rs); the version is set in `rust-toolchain.toml`
- Node.js 22.23 or newer (22, 24 and 26 are supported) and pnpm 10
- The WebAssembly tools, in exactly these versions:

  ```bash
  cargo install wasm-pack --version 0.15.1 --locked
  cargo install wasm-bindgen-cli --version 0.2.130 --locked
  ```

`scripts/dev.sh doctor` shows what is missing.

### Run it

```bash
scripts/dev.sh setup      # once: dependencies, WebAssembly core, local database
scripts/dev.sh dev        # web app on http://localhost:5173, API on http://localhost:8787
```

The local development server needs no setup code: create an account in the browser.

### Test it

```bash
scripts/dev.sh test       # fast checks
scripts/dev.sh check      # everything, including end-to-end tests
scripts/apple.sh test     # Mac and iPhone packages (macOS with Xcode)
```

### Project layout

| Path | Contents |
|------|----------|
| `crates/` | The Rust core: cryptography, vault, sync, the WebAssembly and Swift bindings, `urk` and the SSH agent |
| `apps/web/` | The web app (React and TypeScript) |
| `apps/apple/` | The Mac and iPhone apps (SwiftUI) |
| `cloud/workers/api/` | The server (Cloudflare Workers and D1; also runs in Docker) |
| `deploy/selfhost/` | Docker and Caddy files |
| `docs/` | Requirements, architecture, security, decisions and guides |

[`CLAUDE.md`](CLAUDE.md) has the coding rules and every command.

## Contributing

Bug reports and ideas are welcome in [Issues](https://github.com/hungdohuy/urkey/issues). Never include real passwords, keys or
vault files. For a security problem, don't post the details in public: open an issue that only asks for a private contact.

## License

UrKey is released under the [MIT License](LICENSE). Two bundled data files, the EFF word list and the Public Suffix List, keep
[their own licenses](crates/vault-core/data/README.md).
