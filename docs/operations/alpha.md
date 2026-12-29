# Alpha release checklist (0.1.5)

What "alpha" means here: the owner's own devices, **test data only** (milestone M1). Real credentials wait for
the independent review (M2, `docs/roadmap.md`). Results of the last full run are in `PROGRESS.md`.

## Ready
- One version everywhere: `0.1.5` (CLI, web, Apple apps). Raise `Cargo.toml`, `apps/web/package.json` and
  `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `apps/apple/Config/Base.xcconfig` together.
- No known vulnerable or yanked production dependency (`cargo deny check`, `pnpm audit --prod`).

## Before each alpha build
```bash
scripts/dev.sh check
scripts/apple.sh test && scripts/apple.sh e2e
scripts/apple.sh uitest && scripts/apple.sh ios && scripts/apple.sh uitest --ios
```

## Owner steps, in order
1. **Server: done 2026-12-25** (Cloudflare, `docs/operations/deploy.md`). Self-hosting stays possible (`docs/operations/selfhost.md`).
2. **Invite yourself:** `scripts/deploy.sh admin user add <email>`; the servers have no sign-up (ADR 0027 §4).
3. **Apple team id (O-18):** copy `apps/apple/Config/Local.xcconfig.example` to `Local.xcconfig`, set the team id and
   `URKEY_API_ORIGIN[config=Release]` to your server, then build (below); Debug builds keep the local API. **A Release build without a team id cannot store its keys** (it never
   falls back to the login keychain), so it cannot create an account or sign in.
4. **Notarize the Mac app / TestFlight for iPhone** (N6, R-REL-2).
5. **Manual checks:** `docs/operations/manual-test.md` §5, §7, §8, §9, §11.
6. Use it for two weeks with test data on two devices and the CLI (M1).

## Mac app for your own use: with or without Touch ID unlock
```bash
scripts/apple.sh app --touch-id      # target/apple/app-touch-id/UrKey.app
scripts/apple.sh app --no-touch-id   # target/apple/app-no-touch-id/UrKey.app
```
Both use the server of `deploy.env` (or `URKEY_API_ORIGIN`). The app notices which kind it is and shows the matching settings.

| | `--touch-id` | `--no-touch-id` |
|--|--|--|
| Unlock | Touch ID or master password | master password |
| Touch ID to approve SSH requests | yes | yes |
| Needs | your Apple team in `Local.xcconfig` | nothing |
| Opens | free account: until the profile ends, 7 days at most (the script prints the date); paid: longer | always |
| After an update | no question | macOS asks for the Mac login password |
| Built from | the working folder | the last commit; it is the app of the public download |

## Signed Mac build
`scripts/apple.sh app --touch-id` makes it.

**With a free Apple account ("Personal Team")** this works on your own Mac (checked 2026-12-25: Keychain, App Group, the Touch ID key
item, create/lock/unlock), with limits:
- the provisioning profile **expires after 7 days**; build again, or the app no longer opens. The vault data stays;
- no notarization, no TestFlight, no iPhone AutoFill: those need the paid program;
- use another bundle id (`PRODUCT_BUNDLE_IDENTIFIER[sdk=macosx*]`, see the example file), so the free team does not claim
  `dev.urkey.app`.

A signed build keeps its data and SSH socket in the App Group container, not where the ad-hoc build keeps them: sign in again and
copy the `IdentityAgent` line from Settings › SSH into `~/.ssh/config` again.

## Known limits of the alpha
- The Mac editor cannot change an icon by hand; icons still arrive by themselves (switch in Settings › General).
- Pre-approving iTerm needs its session restoration off; Homebrew `tmux` always asks (ADR 0028).
- No undo for delete; no R2 snapshots (use the encrypted export); a server rollback may need a manual resync (O-15).
