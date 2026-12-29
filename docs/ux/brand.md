# UrKey brand

Owner-provided brand (2026-11-28): the UrKey wordmark, a hexagonal shield mark with a keyhole,
dark and light app icons, and a favicon. The source sheet is `docs/ux/assets/brand-sheet.png`.
The colour tokens in `design-principles.md` §3.2 are derived from it.

## 1. Name

- In every user-visible text (window titles, headings, messages, notifications, file text such
  as the Emergency Kit, the bundle display name, the web `<title>`) the product is written
  **UrKey**: capital U, capital K.
- Code, identifiers, package/crate/binary names, file names, storage keys, event names and log
  targets keep their existing spelling (`urkey`, `Urkey`, `urk`). Renaming them is not part of
  the brand rule.
- The CLI binary is still `urk`; its help text names the product "UrKey".

## 2. Mark and icons

| Asset | Where | Source |
|-------|-------|--------|
| App icon (macOS) | `apps/apple/Urkey/Assets.xcassets/AppIcon.appiconset` | "App Icon (Dark)" from the sheet, full-bleed square (the system applies the mask) |
| Brand mark in the app | `Assets.xcassets/BrandMark.imageset` (onboarding, lock screen, About) | same artwork |
| Web favicon | `apps/web/public/favicon.png` (64 px) + `apple-touch-icon.png` (180 px) | same artwork |

The icons are raster crops of the owner's sheet (about 300 px of source, scaled up). They are
placeholders until the owner supplies a 1024 px (or vector) master; replace the files with the
same names and sizes when it arrives (`scripts/brand/icons.sh` regenerates them).

Clear space around the mark is at least a quarter of its width. Do not recolour, outline, rotate
or put the mark on a busy background; on light surfaces use it inside its navy tile.

## 3. Colour

The mark is a blue gradient on deep navy. Brand tokens (decoration only — never text on white):

| Token | Value | Use |
|-------|-------|-----|
| `--brand-1` | `#22D3FF` | gradient start (cyan) |
| `--brand-2` | `#1A7BFF` | gradient middle (azure) |
| `--brand-3` | `#2A3FE0` | gradient end (indigo) |
| `--brand-ink` | `#070B22` | the navy the mark sits on |
| `--brand-gradient` | 135°, 1 → 2 (55%) → 3 | hero areas, the mark tile, focus of onboarding |

UI tokens (all text pairs ≥ 4.5:1, checked by `apps/web/src/ui/tokens.test.ts`):

| Token | Light | Dark |
|-------|-------|------|
| `--surface-0` / `-1` / `-2` | `#F3F6FC` / `#FFFFFF` / `#FFFFFF` | `#070B22` / `#0C1332` / `#131B42` |
| `--border` | `#D8DFEE` | `#25305C` |
| `--text-1` / `-2` / `-3` | `#0A1130` / `#434E78` / `#5C6890` | `#EEF3FF` / `#AAB6D8` / `#8693BB` |
| `--accent` / `-hover` / `-text` | `#0A6BC7` / `#08569F` / `#FFFFFF` | `#2CC5FF` / `#62D6FF` / `#03122E` |
| `--ok` / `-bg` | `#12763F` / `#E3F4EA` | `#4FD08C` / `#0E2D1E` |
| `--warn` / `-bg` | `#8A5700` / `#FDF1DA` | `#F2B94B` / `#33270C` |
| `--danger` / `-bg` | `#C1252C` / `#FDECEC` | `#FF8E8A` / `#3A1518` |
| `--info` / `-bg` | `#0A6BC7` / `#E7EEFE` | `#2CC5FF` / `#0E2347` |
| `--type-login` / `-note` / `-ssh` / `-unknown` | `#0A6BC7` / `#9A5F00` / `#6A3CC8` / `#6B7795` | `#2CC5FF` / `#F2B94B` / `#B89BFF` / `#8D99BE` |

Light mode uses the azure of the icon's ribbon, darkened until white text on it keeps 4.5:1 (cyan fails contrast on white; until 2026-12-29
it was the stronger royal blue `#1756E6`);
dark mode uses the cyan end on navy, matching the wordmark's "Key". The macOS app mirrors these
values in `apps/apple/Urkey/Theme.swift`.

## 4. Style

- Dark mode is the brand's home: navy surfaces, cyan accent, white primary text — like the sheet.
- Rounded, soft geometry (the mark's 30° corners): radii from §3.2, no sharp boxes.
- The gradient appears in a few places only: the mark and the onboarding/lock header. Buttons
  and everything else stay flat (accent colour).
- Web landing page (`screens.md` §3.1): navy hero and footer in both themes, the gradient as the hero's ribbons, two blue
  bands (`#0A6BC7` to navy, so white text keeps 4.5:1). It may show several illustrations and animated diagrams (`apps/web/src/landing/scenes.tsx`).
  The illustrations are WebP from `scripts/brand/vector-art.mjs` (§5.2; they are in every install: keep them few).
- Item-type tints, states and the writing style are unchanged (§3.3–3.6).
- Native apps: the same palette, but the system draws the chrome (Liquid Glass, sidebars, sheets). The
  mark appears on the lock, onboarding and privacy-cover screens only, not in toolbars, the sidebar or the
  AutoFill sheet. See [`native-ui-refresh.md`](native-ui-refresh.md) §3.

## 5. Illustrations

Illustration sheet supplied by the owner (`docs/ux/assets/illustration-sheet.png`, 1536 x 1024, six
pictures with baked-in captions). No third-party artwork.

`scripts/brand/illustrations.sh` cuts the six pictures (390 px squares that stop above the captions),
removes the sheet's dark vignette and writes one transparent 512 px `Illustration*.imageset` per picture
into `apps/apple/Urkey/Assets.xcassets` (single `2x` entry; the source is low-resolution, so the art is
shown at about 128 to 200 pt). The matte (`illustrations.swift`) is a difference matte against a smooth
estimate of the neutral background, kept opaque where the pixel is saturated blue (outlines, keyhole), with
the background taken out of the glow's colour and the crop border faded. It was checked on white and on
the brand navy `#070B22` with no grey fringe; the sheet's soft ground shadow remains as a faint arc under
the art on dark surfaces. Run `scripts/brand/illustrations.sh [sheet.png]` to regenerate after the owner
replaces the sheet (same layout) or a higher-resolution version.

| Picture | Image set | Used for |
|---------|-----------|----------|
| Empty Vault / Welcome | `IllustrationEmptyVault`, `IllustrationWelcome` (same art) | empty vault (Mac list, iOS Vault tab); the welcome screen |
| No Results | `IllustrationNoResults` | "No items match" (Mac list), "No results" (iOS Search tab) |
| Sync Your Vault | `IllustrationSync` | the sign-in step ("Sign in on this Mac/iPhone": the vault syncs to this device) |
| Vault Locked, Generate Password, Import Your Data | `IllustrationLocked`, `IllustrationGenerate`, `IllustrationImport` | in the catalog, not wired yet (the lock screen keeps the brand-mark header) |

Rules: use `Illustration(.emptyVault)` (`apps/apple/Urkey/Illustration.swift`); it is decorative
(hidden from VoiceOver), 168 pt by default, grows at most 20 % with Dynamic Type and drops to 88 pt at
accessibility sizes. One illustration per screen, only on empty, welcome and setup states, never in lists,
toolbars or dialogs, and never together with the brand-mark header on the same screen (the welcome and
sign-in steps replace it). The title and text beside it carry the meaning.

### 5.1 State illustrations (catalog, 2026-11-28)

The owner's `docs/ux/assets/UrKey Illustration States Catalog.png` (1536 x 1024, ten full-screen and nine spot
pictures on a near-white background, each with a baked-in caption) is cut by `scripts/brand/illustrations.sh`
(`illustrations.swift --catalog`; the 19 crop boxes are constants found by analysing the image and stop above
the captions, so no caption text is in an asset). The source is only about 300 px per full-screen cell: full-screen
art is exported at 512 px, spot art at 256 px (single `2x` entry, high-quality interpolation).

Matte: alpha is a soft ramp of the distance from white (0.02 to 0.35), colour un-matted against white. Saturated
blue, red and green stay opaque; the pale base and glow become semi-transparent pale blue; card and window faces
become see-through, so on navy they read as dark glass with pale-blue lines. A second variant (flood-filling the
background so enclosed faces stay opaque, `--matte=fill`) left ragged glow patches on navy and was rejected. On white the
result equals the original; no tile behind the art is needed in dark appearance. The AutoFill extension has its own
asset catalog: it carries copies of `IllustrationAutofillEmpty` and `IllustrationWait` (`Illustration.swift` lives in
`Shared/` for it).

| Asset set | Catalog cell | Where it is used | Size |
|-----------|--------------|------------------|------|
| `IllustrationOffline` | You're offline | popover of the sync indicator (tap it when offline) | 120 pt |
| `IllustrationUpdate` | Update UrKey to keep syncing | same popover, update-required state | 120 pt |
| `IllustrationDeviceRemoved` | This device was removed | `RevokedView`, Mac and iOS | 168 pt |
| `IllustrationKit` | Keep these two keys somewhere safe | Emergency Kit (Mac 112 pt, iOS 80 pt) | 112 / 80 pt |
| `IllustrationAllClear` | Everything is up to date | Needs attention, nothing to review (Mac, iOS) | 168 pt |
| `IllustrationConflict` | Two versions, choose which to keep | header of the conflict comparison | 96 pt |
| `IllustrationWait` | Try again in a moment | throttle notice (lock screen, AutoFill sheet, password sheet); replaces the brand mark on the lock screen while waiting | 88 pt |
| `IllustrationSearchStart` | Type to search | iOS Search tab before a query | 168 pt |
| `IllustrationAutofillEmpty` | No login for this site yet | AutoFill sheet, no saved login | 128 pt |
| `IllustrationSelectItem` | Pick an item to see it | Mac empty detail pane | 160 pt |
| `IllustrationNoEvents` | No security events yet | Settings › Activity | 72 pt |
| `IllustrationNoSSHKeys` | No SSH keys... | Settings › SSH (Mac), empty key list | 72 pt |
| `IllustrationNoKeyImported` | No key imported yet | SSH key editor, before an import | 72 pt |
| `IllustrationMenubarEmpty` | No logins yet (menu bar popover) | menu bar popover with no logins | 72 pt |
| `IllustrationSingleDevice` | This is your only device | Settings › Devices, above the list when only one device is active | 72 pt |
| `IllustrationTypeLogin` / `TypeNote` / `TypeSSH` | No logins / secure notes / SSH keys yet | empty list of the Logins, Secure Notes, SSH Keys categories | 96 pt |
| `IllustrationBiometricOn` | Biometric set up | Settings › Security, beside the status line when Face ID / Touch ID is on | 48 pt |

Spot pictures default to 72 pt in `Illustration`; at accessibility Dynamic Type sizes every picture is capped at 88 pt
or its own base size, whichever is smaller. The brief for the commissioning is `illustration-brief.md` (delivered).

### 5.1 The "missing" sheet (2026-11-28)

`docs/ux/assets/UrKey Illustration missing.png` adds **Create** (create-account step), **Recovery** (Recovery Key
and new-password steps), **SSHPrompt** (the SSH signing prompt) and better **Generate** and **Import** pictures
(these replace the first sheet's two). `scripts/brand/illustrations.sh` cuts them (`illustrations.swift --missing`).
Wired: Create, Recovery, SSHPrompt, Generate (the iPhone Generator tab). **Import** is not wired: the apps have no
import-passwords screen yet (only the SSH key import), so the picture waits for that feature.

### 5.2 Vector versions of every picture (2026-12-25)

All pictures are redrawn as vectors at the owner's request, because the sheets hold only about 300 px of each (150 px for the small ones) and
the enlarged crops were soft on Retina screens, with see-through cards in dark mode. Same scenes and palette; the sources are
`docs/ux/assets/vector/*.svg`, one per picture. **They replace the crops of §5 and §5.1**; which screen shows which picture, and at what size, is
unchanged. Cards and screens are solid white and only the backdrop is semi-transparent, so one file works in light and dark appearance.

The logo in them is still the owner's: it is cut from `brand-sheet.png` at its own size, never redrawn. In `kit`, `all-clear` and `recovery` it sits in a
round badge, like in the other pictures.

`node scripts/brand/vector-art.mjs` renders them: 640 px PNG (384 px for the nine small ones) into the `Illustration*` sets of the app and the AutoFill
extension, and the eight pictures in its `WEB_SIZES` list also to `apps/web/src/landing/img/*.webp` for the landing page. To change a picture,
edit its SVG and run the script. `illustrations.sh` stays for new sheets from the owner; it runs this script last, so a new picture for
an existing set needs its SVG removed from the list in `vector-art.mjs`.
