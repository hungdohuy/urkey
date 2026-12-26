# Mac download (GitHub release)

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
- Limits: no Touch ID unlock.

## Install
1. Download `UrKey-<version>.dmg` and `SHA256SUMS` into the same folder and check them: `shasum -a 256 -c SHA256SUMS`.
2. Open the DMG and drag UrKey to Applications.
3. Open UrKey. macOS says it cannot check the app. Choose **Done**, then System Settings › Privacy & Security › **Open Anyway**. Do
   this only if the checksum matched.

After an update macOS may ask for your Mac password so that the new version can read its keys: each ad-hoc build is a new app to it.

The checksum shows that the file is the one published here. It does not replace notarization or a review.

## Publish a version (owner, or at the owner's request)
1. Raise the version in the three places named in `alpha.md`, run the checks there, commit.
2. `scripts/apple.sh dmg` writes `target/release-mac/UrKey-<version>.dmg` and `SHA256SUMS`.
3. Open the DMG and the app once.
4. Tag **the commit the DMG was built from** as `v<version>`, push the tag, and create the release with both files:
   `gh release create v<version> --verify-tag --prerelease --title "UrKey <version> (alpha)" --notes-file <file> <dmg> SHA256SUMS`.
5. Put the version, size and checksum into `apps/web/src/landing/download.json`. A test fails while its version differs from the web app's.
6. Deploy the web app after the release is public, so its download link works.
