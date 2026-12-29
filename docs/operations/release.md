# Mac downloads (GitHub release)

The DMG on the [releases page](https://github.com/hungdohuy/urkey/releases) is an alpha for **test data only** (M2).
The newest version is GitHub's "latest" release, not a pre-release (owner decision 2026-12-29): the front page of the repository shows only that one.
Its title and notes say that it is an alpha.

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

## Branches (owner decision 2026-12-29)
- **`dev`** is where work is committed. **`main`** changes only through a pull request from `dev`, and by a release.
- A pull request does not raise the version. `scripts/release.sh` does that on `main` and tags it `v<version>`.

```bash
scripts/dev.sh check                  # on dev, with everything committed
scripts/release/private.sh            # no server address, team id or email in what is about to be public
git push -u origin dev
gh pr create --base main --head dev   # then merge it on GitHub with "Create a merge commit"
```
Use a merge commit, not "Squash" or "Rebase": those make new commits, and `dev` and `main` then no longer have the same history.

## Publish a version (owner, or at the owner's request)
```bash
git switch main                       # after the pull request is merged; the script gets the newest main itself
scripts/release.sh 0.1.5 --rehearse   # build and check everything; nothing leaves this Mac
scripts/release.sh 0.1.5              # the same (finished steps are kept), then publish after you type "yes"
```

The script stops if `main` has commits that did not come through a pull request. It then:
1. asks what is new, for the release notes (`--notes <file>` skips the question);
2. raises the version in every file, commits it and tags that commit on this Mac;
3. builds the DMG and `urk` from that commit, and puts the version, size and checksums into the installer, website, README and `PROGRESS.md`;
4. looks for private settings in what will be public, starts the app from the DMG, installs both downloads into a temporary folder
   and runs `scripts/dev.sh check`; `--full` adds `scripts/apple.sh test`;
5. shows a summary and waits. **Look at the DMG window here.** Only `yes` goes on;
6. pushes `main` and the tag, brings `dev` to the same commit (if `dev` has newer work it says so: run `git merge main` there), publishes the GitHub release, downloads it again to compare the checksums, deploys the website and checks it.

If a step fails, bring the fix to `main` through `dev` and a pull request, and run the same command again: release commits that are not
public yet are made again on top of it. A tag that is on GitHub never moves: a mistake after that needs the next
version. The script never deploys the API: run `scripts/deploy.sh migrate` and `scripts/deploy.sh api` first when the server changed.
The text around the list of news is `scripts/release/notes.md`; logs are in `target/release/<version>/`.
`tests/integration/release_sh.sh` tests the script against a made-up repository.
