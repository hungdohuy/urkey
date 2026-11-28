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
| `--accent` / `-hover` / `-text` | `#1756E6` / `#1145C4` / `#FFFFFF` | `#2CC5FF` / `#62D6FF` / `#03122E` |
| `--ok` / `-bg` | `#12763F` / `#E3F4EA` | `#4FD08C` / `#0E2D1E` |
| `--warn` / `-bg` | `#8A5700` / `#FDF1DA` | `#F2B94B` / `#33270C` |
| `--danger` / `-bg` | `#C1252C` / `#FDECEC` | `#FF8E8A` / `#3A1518` |
| `--info` / `-bg` | `#1756E6` / `#E7EEFE` | `#2CC5FF` / `#0E2347` |
| `--type-login` / `-note` / `-ssh` / `-unknown` | `#1756E6` / `#9A5F00` / `#6A3CC8` / `#6B7795` | `#2CC5FF` / `#F2B94B` / `#B89BFF` / `#8D99BE` |

Light mode uses the azure end of the gradient as the accent (cyan fails contrast on white);
dark mode uses the cyan end on navy, matching the wordmark's "Key". The macOS app mirrors these
values in `apps/apple/Urkey/Theme.swift`.

## 4. Style

- Dark mode is the brand's home: navy surfaces, cyan accent, white primary text — like the sheet.
- Rounded, soft geometry (the mark's 30° corners): radii from §3.2, no sharp boxes.
- The gradient appears in a few places only: the mark and the onboarding/lock header. Buttons
  and everything else stay flat (accent colour).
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

A brief for commissioning the remaining illustrations (screens, texts, specs, file names) is in `illustration-brief.md`.
