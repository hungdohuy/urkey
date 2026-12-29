# 0026. Item icons

- Status: **Proposed** (owner to accept). Supersedes nothing.
- Date: 2026-11-28
- Requirements: V1.1 native apps (UI). Related: data-model §1.7, threat model §7a, ADR 0022.

## Context
List rows show a generic glyph per item type. The owner wants a login to carry a recognisable icon,
without UrKey contacting any site on its own and without a third-party favicon service.

## Update 2026-11-28 (owner decisions, still Proposed)
- **Fetch policy.** Supersedes "only on button" and the later "after the first save". While the user
  edits a login, when the website field holds a valid URL and has not changed for **3 seconds** (every
  change restarts the timer), the app makes **one** fetch attempt for that URL and puts the result into
  the editor's in-memory icon (the tile shows it at once, with a small progress indicator). Nothing is
  written to the vault by the fetch: Save stores the icon with the item, Cancel discards it. Rules: only
  with the Settings switch on; never over an icon whose `source` is `custom` or `builtin`, or that the
  user chose or removed in that session; when editing an existing login only after the website value was
  changed in that session and only over no icon or a `fetched` one; one attempt per distinct URL value;
  a result that arrives after the website changed again, or after Save or Cancel, is dropped; a failure
  is silent (the letter tile stays), while the explicit menu item still shows its message. Settings ›
  General › "Fetch site icons automatically" (on by default) turns this off.
- **Letter tile.** A login without an icon shows a generated tile: the first letter or digit of its
  title on a tint chosen by a stable hash of the title. It is display only (computed in the views, never
  stored) and follows title edits. Notes and SSH keys keep their type glyphs.
- **Menu.** (Off on the Mac for the alpha, owner decision 2026-12-25; the iPhone and iPad keep it.) The editor's icon tile is the control. It has no fetch button (owner decision 2026-11-29: the
  site icon is fetched only by itself, ~3 s after the website stops changing; a manual fetch menu item was
  removed). The menu offers "Choose from collection…", "Choose image…" and "Remove icon". With the Settings
  switch off nothing is ever fetched.
- **Built-in collection.** 24 symbols (Lucide drawings since 2026-12-28; the ids did not change, and icons picked earlier keep their
  stored picture) on brand-palette tints, drawn once on the device to a 64 px PNG
  and stored like a custom icon with `source = "builtin"` and `id` (optional, at most 40 characters of
  `[a-z0-9.-]`, validated in `vault-core`). Unknown `source` strings stay accepted. No network.
- **Privacy note, plainly.** With the automatic fetch the website learns the user's IP address and the
  time about 3 seconds after they stop typing its address into a login, **even if they then cancel the
  login or never save it**. It learns nothing else (no title, username, password or other site). Users who
  do not want that turn the setting off; the manual menu item stays explicit.

## Update 2026-12-29 (owner decision, still Proposed)
- **Google's icon service first.** The fetch asks `https://www.google.com/s2/favicons?domain=<host>&sz=64`, and the
  site itself (as below) only when Google has no icon or does not answer. This reverses the rejected alternative
  "third-party favicon service". **Privacy, plainly:** Google learns the host name of every website typed into a login on
  a native app, with the IP address and the time. It gets the host name only: no path, port, title, user name or
  cookie. Private, local and single-word hosts and IP addresses are never sent to it. When and how often a fetch
  happens is unchanged (once, ~3 s after typing; the Settings switch turns it off and the text beside it says this).
- **Time limits.** 5 s for each request, 10 s for the whole fetch. It runs beside the editor: Save never waits for it.
- **Round corners.** A picture that reaches into its corners fills the tile and is cut by the tile's round corners; a
  logo with empty corners keeps a small margin.

## Decision
- **Stored in the item.** An optional top-level `icon` object (`png` base64 ≤ 24 KiB, `source`
  `fetched|custom`, optional `fetched_from` origin) inside the encrypted body (data-model §1.7). It
  syncs to every device with the item. Unknown-key preservation means older clients keep it; the
  item schema version does not change.
- **Fetch on request** (see the update above for the automatic first fetch). When the user chooses it "Fetch icon" in the login editor, the app does
  plain GETs against the website the user entered: the page (to read `<link rel=icon>` tags), then
  `/favicon.ico` as a fallback. Nothing is fetched on sync, on unlock, or when the website changes.
- **Hardened fetcher** (`UrkeyKit/IconFetcher`): http(s) only (http only for local test hosts),
  ephemeral session, no cookies, credentials or referrer, User-Agent `UrKey`, 5 s per request and 10 s in all, at most 3
  redirects that must stay https and must not reach loopback/private/link-local addresses unless the
  original host was one, body caps (256 KB HTML, 512 KB image).
- **Normalisation.** Images are decoded with ImageIO (single frame, at most 2048 px, SVG skipped),
  scaled into a 64×64 transparent canvas and re-encoded as PNG (this strips metadata; a multi-image
  `.ico` uses its largest image, animated formats are refused); if over
  24 KiB, 48 then 32 px.
- **Custom and remove.** The user can pick their own image (same normaliser) or remove the icon.
- **Validation** in the Rust core: invalid base64, non-PNG or oversize icons are dropped on save;
  the item still opens. Summaries and detail expose `icon_png`.
- Out of scope: the AutoFill extension (ignores icons, no network or image code), the web app UI
  (it preserves the key).

## Alternatives considered
- Third-party favicon service: leaks every visited site to a third party. Rejected; chosen by the owner on 2026-12-29 (see
  the update above).
- Automatic fetch on save: contacts sites without a user action. Rejected by the owner.
- Local cache outside the item: would not sync; the server would need to see it. Rejected.

## Consequences (security, UX, maintenance)
- Privacy: a fetch tells the site that the user's IP made a request, and nothing else about the vault.
  The icon is part of the encrypted item, so the server never sees it; record size grows by at most
  about 32 KiB (still within the padded size classes and the 1 MiB body limit).
- A fetched image is untrusted input: decoded by ImageIO and re-encoded, never stored as received.
  A malicious site could still serve a misleading icon (cosmetic only).
- Items grow; sync and export carry the icons. Removing an icon shrinks the item.
- Maintenance: the fetcher needs tests for its parsing, caps and redirect rules (done in UrkeyKit).
