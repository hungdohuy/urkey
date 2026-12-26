**This is an alpha. Use test data only** until the independent security review is done.

## What's new
{{WHATS_NEW}}

## Install
You need macOS 26 or newer for the Mac app. Copy the command from the setup guides on your UrKey web app, or run this in a copy of the code:

```bash
sh apps/web/public/install.sh app    # the Mac app
sh apps/web/public/install.sh        # urk
```

**By hand:**
1. Download `UrKey-{{VERSION}}.dmg` and `SHA256SUMS` into the same folder and check the file there:
   ```bash
   shasum -a 256 -c SHA256SUMS
   ```
2. If you have an earlier version, quit UrKey first. Open the DMG and drag UrKey to Applications.
3. Open UrKey. This alpha is not notarized by Apple, so macOS can block it the first time. If the checksum matched, go to System Settings › Privacy & Security and choose **Open Anyway**.

Your vault stays when you update. macOS may ask for your Mac password, so that the new version can read its keys.

| File | SHA-256 |
|------|---------|
| `UrKey-{{VERSION}}.dmg` | `{{APP_SHA256}}` |
| `urk-{{VERSION}}-macos.tar.gz` | `{{URK_SHA256}}` |

## Good to know
- UrKey's own server is by invitation: you need a setup code. For a server you run yourself, turn on **Use my own server**.
- Choose **No server? Keep it on this Mac only** to use the app without a server. That Mac then has the only copy, so export an encrypted copy to another disk.
- This build has no Touch ID unlock. Its keys are in your login keychain.
- The app is an ad-hoc signed debug build, with the sandbox and the hardened runtime on. [What that means](https://github.com/hungdohuy/urkey/blob/main/docs/operations/release.md)
