# 0031. Vaults that group items

- Status: Proposed (built 2026-12-29 at the owner's request; waiting for the owner's review)
- Relates to: data-model §1, sync.md, ADR 0017 (export), ADR 0026 (unknown keys are kept), ADR 0027 (where the data lives)

## Context
The owner wants several vaults or profiles, to keep the logins, keys and notes of one part of life together. Tags do not
do that: an item has many, they have no existence without items, and nothing starts "in" one.

One account has one vault key. A group with its own key (for sharing, or to hide a group) would change the crypto design,
the server and every client. The owner asked for grouping, not for a second secret.

## Decision
1. **A vault is an item record** of the new type `vault`: its title is the name (1–50 characters), `fields` is empty. It is
   encrypted, synced, versioned and conflict-checked like any item. The server sees one more record and cannot tell it
   from a login.
2. **An item points to its vault** with the optional top-level key `vault_id` (the vault's item id). An item is in exactly
   one vault. No `vault_id`, or one whose vault does not exist, means **Personal**: the default, which has no record and
   cannot be renamed or deleted. A vault is never in a vault.
3. **Deleting a vault never deletes items.** Its record is deleted; the items point to nothing and so are in Personal. The
   dialog says how many. Nothing is rewritten, so an item edited on another device at that moment is not a conflict.
4. **Names** are unique in one account, whatever their case, and not "Personal". Two devices that make the same name while
   offline end with two vaults of that name; both are shown.
5. **The core does the work** (`client-core`): `list_items` gives each item's `vault_id` (null for Personal) and leaves
   vaults out, as do search, AutoFill and the agent; `list_vaults`, `save_vault`, `delete_vault`, `move_item` are new.
6. **Export** holds the vaults too. A restore gives items new ids, so vaults are made first and items get the new id; a
   vault whose name is already in use takes the items in.
7. **Screens.** The Mac and web sidebar start with the chosen vault ("All vaults" at first), the iPhone has it in the
   title menu. Categories, tags, the search beside the list and new items follow it. The editor has a "Vault" choice and
   the item menu "Move to vault", both only once there is a second vault. AutoFill, the menu bar panel, the iPhone's
   Search tab, the SSH agent and Needs attention always use every vault.

## Consequences
- **A vault is order, not protection.** Unlocking opens all of them and the SSH agent offers the keys of all of them.
- Crypto, sync protocol and server are unchanged; the item schema stays 1.
- A client from before this shows a vault as an unsupported, read-only item, and keeps `vault_id` when it edits an item.
  If it deletes such an item, that is the same as deleting the vault.
- ADR 0027 and the setup screens call the whole store "your vault". Both uses stay; where it matters the text names the
  group ("Delete the vault “Work”?").
- The CLI lists (`urk vaults`, `urk item list --vault <name>`) but does not make or change vaults yet.

## Alternatives rejected
- A key per vault: only useful with sharing or separate passwords. It can come later; these records would then be the place
  for it.
- The vault's name on every item: a rename would rewrite every item, and a vault could not be empty.
- A list of vaults in one settings record: two devices changing it at once would conflict on the whole list.
