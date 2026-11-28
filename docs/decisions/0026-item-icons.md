# 0026. Item icons

- Status: **Proposed** (owner to accept). Supersedes nothing.
- Date: 2026-11-28
- Requirements: V1.1 native apps (UI). Related: data-model §1.7, threat model §7a, ADR 0022.

## Context
List rows show a generic glyph per item type. The owner wants a login to carry a recognisable icon,
without UrKey contacting any site on its own and without a third-party favicon service.

## Update 2026-11-28 (owner decisions, still Proposed)
- **Fetch policy.** Supersedes "only on button". The icon is fetched **automatically once** when a *new*
  login with a valid website is first saved and has no icon yet: never for edits, never over an icon the
  user chose, never after the user removed the icon in that editing session, and one attempt only (no
  retry loop). The save never waits for the site: the item is saved first, then the fetch runs in the
  background and, on success, writes the icon through the normal save path (one extra revision). If the
  item got an icon meanwhile, or is open in the editor, the late result is dropped. A failure is silent.
  Settings › General › "Fetch site icons automatically" (on by default) turns the automatic fetch off.
- **Menu.** The editor's icon tile is the control: "Fetch from website" / "Refresh from website" (same
  action; a failed refresh keeps the old icon and shows the message, a success replaces it), "Choose from
  collection…", "Choose image…", "Remove icon". The manual fetch always works, whatever the setting.
- **Built-in collection.** 24 symbols on brand-palette tints, drawn once on the device to a 64 px PNG
  and stored like a custom icon with `source = "builtin"` and `id` (optional, at most 40 characters of
  `[a-z0-9.-]`, validated in `vault-core`). Unknown `source` strings stay accepted. No network.
- **Privacy note.** With the automatic fetch the website learns the user's IP address and the time at
  the moment a login for that site is created, without a button press at that moment. It learns nothing
  else. Users who do not want that turn the setting off; the manual button stays explicit.

## Decision
- **Stored in the item.** An optional top-level `icon` object (`png` base64 ≤ 24 KiB, `source`
  `fetched|custom`, optional `fetched_from` origin) inside the encrypted body (data-model §1.7). It
  syncs to every device with the item. Unknown-key preservation means older clients keep it; the
  item schema version does not change.
- **Fetch on request** (see the update above for the automatic first fetch). When the user chooses it "Fetch icon" in the login editor, the app does
  plain GETs against the website the user entered: the page (to read `<link rel=icon>` tags), then
  `/favicon.ico` as a fallback. Nothing is fetched on sync, on unlock, or when the website changes.
- **Hardened fetcher** (`UrkeyKit/IconFetcher`): http(s) only (http only for local test hosts),
  ephemeral session, no cookies, credentials or referrer, User-Agent `UrKey`, 8 s timeout, at most 3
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
- Third-party favicon service: leaks every visited site to a third party. Rejected.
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
