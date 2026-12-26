# Mac downloads (GitHub release)

The DMG on the [releases page](https://github.com/hungdohuy/urkey/releases) is an alpha for **test data only** (M2).

## What the DMG is
- Built by `scripts/apple.sh dmg` from a clean copy of the committed code, never from the working folder. `Local.xcconfig` (team id)
  cannot get in, and the script stops if it finds a path of this Mac, a provisioning profile or the wrong server.
- **Ad-hoc signed, not notarized.** Notarization needs the paid Apple Developer Program (R-REL-2, O-18). A build signed with a
  free account must not be published: it opens only on its owner's Mac, and its certificate names the owner.
- The **Debug configuration**, optimized, with the hardened runtime and the sandbox on and no `get-task-allow`. Only this configuration
  can keep its keys without a team id: they go to the login keychain (`native-apps.md` §2.2). The rule that a Release build never does
  this is unchanged. The Debug launch arguments (test mode, another local API address) are in it.
- **Server:** the build takes `URKEY_API_ORIGIN` from the environment or the git-ignored `deploy.env` and stops without it, so the address
  is in the app but not in the repository. The forms don't name it; "Use my own server" replaces it (up to 0.1.1: `http://localhost:8787`,
  with a "Server" field under "Advanced").
- Its window has a background, large icons and an arrow from UrKey to Applications. `scripts/release/dmg.sh` packs it: `dmg/window.py`
  writes the window's settings (no Finder window opens, no package is downloaded) and `dmg/background.svg` is the picture. After a
  change to the picture run `node scripts/brand/dmg-background.mjs`; the icon positions are in both files.
- The licenses are inside the app: Show Package Contents › Contents › Resources.
- Limits: no Touch ID unlock.

## Install
1. Download `UrKey-<version>.dmg` and `SHA256SUMS` into the same folder and check them: `shasum -a 256 -c SHA256SUMS`.
2. Open the DMG and drag UrKey to Applications.
3. Open UrKey. macOS says it cannot check the app. Choose **Done**, then System Settings › Privacy & Security › **Open Anyway**. Do
   this only if the checksum matched.

After an update macOS may ask for your Mac password so that the new version can read its keys: each ad-hoc build is a new app to it.

The checksum shows that the file is the one published here. It does not replace notarization or a review.

## The installer
`apps/web/public/install.sh` is served by every UrKey web app at `/install.sh` (owner decision 2026-12-26), and is part of its release hash:
- `curl -fsSL https://<app host>/install.sh | sh -s -- app` puts the Mac app into Applications. It stops if UrKey is open, and replaces only UrKey.
- `curl -fsSL https://<app host>/install.sh | sh` puts `urk` into `~/.local/bin`; `sh -s -- app urk` does both.

It has the version and both checksums inside, so a file changed on the releases page alone is refused. It uses no `sudo` and never edits a shell profile.
Two things to know:
- Whoever runs the site can change the script, so installing this way trusts the site once, as the web app does each time (T-3).
- A file from `curl` has no quarantine mark, so macOS usually opens the app without its "not notarized" warning. The checksum is then the only check.

`scripts/release/cli.sh` builds the `urk` download from the release's tag: Apple silicon and
Intel, ad-hoc signed, hardened runtime, with the licenses. `tests/integration/install_sh.sh` tests the installer. There is no Linux download: `urk` keeps
its secrets in a plain file there (development only). After an update macOS may ask for the login password, as for the app.

[`agent-install.md`](../../apps/web/public/agent-install.md), served at `/agent-install.md`, is what an AI agent follows when a person asks it to install UrKey. Keep it in step with the README and the website.

## Publish a version (owner, or at the owner's request)
1. Raise the version in the three places named in `alpha.md`, run the checks there, commit.
2. `scripts/apple.sh dmg` writes `target/release-mac/UrKey-<version>.dmg` and `SHA256SUMS`.
3. Open the DMG, look at its window in light and dark mode, and open the app once.
4. Tag **the commit the DMG was built from** as `v<version>`, push the tag, and create the release with both files:
   `gh release create v<version> --verify-tag --prerelease --title "UrKey <version> (alpha)" --notes-file <file> <dmg> SHA256SUMS`.
5. `scripts/release/cli.sh` builds `urk` from that tag and writes its version and checksum into `apps/web/public/install.sh`. Put the checksum of the DMG there too (`APP_SHA256`). Add the file to the release:
   `gh release upload v<version> target/release-cli/urk-<version>-macos.tar.gz`. Push and deploy only after that.
6. Put the version, size and checksum into `apps/web/src/landing/download.json`. A test fails while its version differs from the web app's.
7. Deploy the web app after the release is public, so its download link works.
