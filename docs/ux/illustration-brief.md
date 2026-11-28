# UrKey illustration brief (for the illustrator)

Status: **delivered 2026-11-28.** The owner supplied `docs/ux/assets/UrKey Illustration States Catalog.png`: all ten
full-screen and nine spot illustrations, cut and wired (see `brand.md` §5 for the inventory). Mapping notes: the brief's
`no-ssh-keys` (Settings › SSH and the SSH key editor) became two cells, `No SSH keys...` (Settings › SSH) and `No key
imported yet` (SSH key editor); `type-login/note/ssh` are the three item-type cells; `no-events` is the "No security
events" cell. Not in the catalog: nothing missing from the tables; the catalog's "Everything is up to date" cell is the
all-clear picture. Original draft (written 2026-11-28 for an artist or AI image tool) follows.
Style reference: `docs/ux/assets/illustration-sheet.png` (the six illustrations already in use).
Brand rules: `docs/ux/brand.md`. In the apps the name is always written **UrKey** (capital U and K).

## 1. What we need

Ten full-screen illustrations (§4) and six small spot illustrations (§5), in the same style as the
existing sheet: one soft rounded pale-blue base, the UrKey shield with its keyhole as the anchor, a few
simple objects around it, a gentle glow. Calm, trustworthy, friendly; not playful or cartoonish, no
characters, no faces, no mascots.

Already delivered and in use: Empty Vault / Welcome, No Results, Sync Your Vault (sign-in).
Delivered but not placed yet: Vault Locked, Generate Password, Import Your Data.

## 2. Style rules

- **Anchor:** the UrKey shield mark (hexagonal shield, gradient blue, keyhole) appears once, large or in
  a round badge, exactly as in the sheet. Do not redraw or alter the mark; use the file
  `apps/apple/Urkey/Assets.xcassets/BrandMark.imageset` or the logo in `docs/ux/assets/brand-sheet.png`.
- **Palette:** brand gradient cyan `#22D3FF` to azure `#1A7BFF` to indigo `#2A3FE0`; navy `#070B22` for
  keyholes and small dark details; pale surfaces `#F3F6FC` / white `#FFFFFF`; soft blue tints of the
  same hues. One warm accent allowed only where the message is a warning (amber `#F2B94B`, small) and one
  green only for "done" (`#12763F` / `#4FD08C`, small). No other colours.
- **Shape language:** rounded rectangles and circles, 2 to 3 px equivalent soft outlines in light blue,
  gentle depth (no hard black shadows). Objects are simple: card, key, folder, cloud, phone, laptop,
  padlock, magnifier, envelope, document.
- **No text in the image** (no letters, no captions, no fake UI text); the app draws all words in the
  user's language. No brand logos or product screenshots of other companies, no real people.
- **Glow and shadow:** keep any glow part of its own layer or leave it out; it must not be baked into
  the background. The apps place the art on both white and dark navy screens.
- **Security tone:** nothing that suggests danger or breach (no skulls, no hackers, no broken locks).
  Problems are shown as "paused" or "waiting", never as an attack.

## 3. Technical specs

- **Format:** transparent PNG at **1024 x 1024 px** (square canvas, art centred with about 8 percent
  margin) **and** an editable vector (SVG or the source file) if the tool allows.
- **Background:** fully transparent, no vignette, no dark card, no baked-in ground shadow. If a soft ground
  shadow is wanted, deliver it as a separate transparent PNG named `<name>-shadow.png`.
- **Light and dark:** one version that works on both is preferred. If the pale base disappears on white,
  deliver `<name>-light.png` and `<name>-dark.png`.
- **Colour space:** sRGB.
- **Sizes in the app:** shown at 112 to 200 pt (up to 600 px on screen), spot art at 64 to 96 pt.
  Details must still read at 112 pt.
- **File names:** exactly the names in the tables (lowercase with hyphens), so they drop in without
  renaming. The app asset name is the CamelCase version shown in the last column.

## 4. Full-screen illustrations (priority order)

| # | File name | Where it appears | The message (the app writes this text; do not put it in the image) | Suggested scene | App asset |
|---|-----------|------------------|--------------------------------------------------------------------|-----------------|-----------|
| 1 | `offline` | Sync banner and the "can't sync" state on Mac and iPhone | "Offline. N changes waiting." Changes are safe on this device and will sync later. | Shield badge on a laptop and phone; a small cloud with a pause or dashed line to it (not a crossed-out cloud); a small check on the device to say "saved here". | `IllustrationOffline` |
| 2 | `device-removed` | Screen shown when another device removes this one | "This Mac was removed from your account." | Shield badge next to a laptop or phone with a gentle unplugged link (a loose cable or a link with a gap); calm, not alarming. | `IllustrationDeviceRemoved` |
| 3 | `update-required` | When the app is too old to sync | "This version of UrKey is too old. Update it to continue." | Shield badge with an up arrow in a circle above a phone or laptop; a small download tray. | `IllustrationUpdate` |
| 4 | `emergency-kit` | Create-account success and the Emergency Kit screen | "Save these two keys somewhere safe, offline. UrKey can't recover them for you." | A folded sheet or card (the kit) with two simple key shapes, a small printer or document tray; a small green check. Shield badge in a corner. | `IllustrationKit` |
| 5 | `all-clear` | "Nothing needs attention" in the attention list | "Nothing needs attention." | Shield badge with a big soft check; one or two sparkles. | `IllustrationAllClear` |
| 6 | `conflict` | When the same item changed on two devices | "Two versions of this item. Choose which to keep, or keep both." | Two overlapping cards with a small split arrow or a fork; shield badge between them. | `IllustrationConflict` |
| 7 | `wait` | The lockout screen after many wrong master passwords | "Too many attempts. Try again in 2:30." Your vault is safe. | Shield badge with a padlock closed on a calm hourglass or clock; no red, no warning triangle. Leave empty space below for a countdown text. | `IllustrationWait` |
| 8 | `search-start` | The iPhone Search tab before any query | "Search your vault." | Large magnifier next to the shield badge with a few faint item cards behind. | `IllustrationSearchStart` |
| 9 | `autofill-empty` | AutoFill sheet when there is no saved login for the site | "No saved login for this site. Open UrKey to sync." | A browser window with a login form and an empty key slot; shield badge; small plus or sync arrow. | `IllustrationAutofillEmpty` |
| 10 | `select-item` | The empty detail pane on the Mac | "Select an item." | Shield badge with a soft arrow pointing left toward a list of cards. | `IllustrationSelectItem` |

## 5. Spot illustrations (smaller, simpler, 64 to 96 pt)

Same style, one object plus the shield, less detail.

| File name | Where | Message |
|-----------|-------|---------|
| `no-events` | Settings › Activity | "No security events yet." (a calm shield with a small checklist) |
| `no-ssh-keys` | Settings › SSH and the SSH key editor | "No SSH keys yet." (a terminal window with a key outline) |
| `menubar-empty` | Menu bar popover | "No logins yet." (tiny key and shield; must read at 64 pt) |
| `single-device` | Settings › Devices | "This is your only device." (one laptop or phone with a shield, faint outlines of other devices) |
| `type-login`, `type-note`, `type-ssh` | Empty state of each item type | "No logins / secure notes / SSH keys." (key, note, terminal; each with the shield) |
| `biometric-on` | When Face ID or Touch ID is turned on | "Unlock with Face ID / Touch ID is on." (a face-scan frame or fingerprint with the shield) |

## 6. Delivery checklist

- One folder per illustration or a single zip: `<name>.png` (1024 px, transparent) plus `<name>.svg`.
- A contact sheet (PNG) showing all of them on white and on navy `#070B22` so we can judge both.
- No captions, no text, no watermark.
- Tell us the licence: the art must be ours to use in the app and the store listing without limits
  (work for hire or full rights).

## 7. After delivery (our side)

Drop the files in a folder; run `scripts/brand/illustrations.sh` (it will be extended to import a folder
of finished PNGs without the background cut-out step), add the new `Illustration` cases and wire each
screen per the tables above. The existing sheet stays as the style reference.
