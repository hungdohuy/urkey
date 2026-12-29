/** Vaults that group items (ADR 0031): the switcher in the sidebar, and making, renaming and deleting one. */
import * as Menu from "@radix-ui/react-dropdown-menu";
import { useState } from "react";
import { errorText, useApp } from "../app/context";
import type { ItemSummary, ItemVault } from "../core/protocol";
import { AddIcon, DeleteIcon, DoneIcon, EditIcon, MoveIcon, SwitchIcon, VaultIcon } from "../ui/icons";
import { Actions, Banner, Button, ConfirmDialog, Modal, TextField, css } from "../ui/kit";
import s from "./vault.module.css";

/** What the vault page shows: every vault, Personal (items in no other vault), or one vault by id. */
export type VaultScope = "all" | "personal" | (string & {});
export const PERSONAL = "Personal";

export function inVault(item: ItemSummary, scope: VaultScope): boolean {
  return scope === "all" || (scope === "personal" ? item.vault_id === null : item.vault_id === scope);
}

export function VaultSwitcher({ vault, onChange }: { vault: VaultScope; onChange: (v: VaultScope) => void }) {
  const { vaults, items, call, toast } = useApp();
  const [editing, setEditing] = useState<ItemVault | "new" | null>(null);
  const [deleting, setDeleting] = useState<ItemVault | null>(null);
  const current = vaults.find((v) => v.id === vault);
  const name = vault === "all" ? "All vaults" : (current?.name ?? PERSONAL);
  const count = deleting === null ? 0 : items.filter((i) => i.vault_id === deleting.id).length;
  const choice = (id: VaultScope, label: string) => (
    <Menu.RadioItem key={id} value={id} className={css.menuItem}>
      <span className={s.check}>
        <Menu.ItemIndicator>
          <DoneIcon size={14} aria-hidden="true" />
        </Menu.ItemIndicator>
      </span>
      {label}
    </Menu.RadioItem>
  );
  return (
    <div className={s.vaultSwitcher}>
      <Menu.Root>
        <Menu.Trigger asChild>
          <button type="button" className={s.vaultButton} aria-label={`Vault: ${name}`} title={name}>
            <VaultIcon size={16} aria-hidden="true" />
            <span className={s.vaultName}>{name}</span>
            <SwitchIcon size={14} aria-hidden="true" className={s.navLabel} />
          </button>
        </Menu.Trigger>
        <Menu.Portal>
          <Menu.Content className={css.menu} align="start" sideOffset={4}>
            <Menu.RadioGroup value={vault} onValueChange={onChange}>
              {choice("all", "All vaults")}
              {choice("personal", PERSONAL)}
              {vaults.map((v) => choice(v.id, v.name))}
            </Menu.RadioGroup>
            <Menu.Separator className={s.menuLine} />
            <Menu.Item className={css.menuItem} onSelect={() => setEditing("new")}>
              <AddIcon size={16} aria-hidden="true" /> New vault…
            </Menu.Item>
            {current !== undefined && (
              <>
                <Menu.Item className={css.menuItem} onSelect={() => setEditing(current)}>
                  <EditIcon size={16} aria-hidden="true" /> Rename vault…
                </Menu.Item>
                <Menu.Item className={`${css.menuItem} ${css.dangerText}`} onSelect={() => setDeleting(current)}>
                  <DeleteIcon size={16} aria-hidden="true" /> Delete vault
                </Menu.Item>
              </>
            )}
          </Menu.Content>
        </Menu.Portal>
      </Menu.Root>
      {editing !== null && (
        <VaultNameDialog
          vault={editing === "new" ? null : editing}
          onClose={(id) => {
            setEditing(null);
            if (id !== null) onChange(id);
          }}
        />
      )}
      <ConfirmDialog
        open={deleting !== null}
        title={`Delete the vault “${deleting?.name ?? ""}”?`}
        description={count === 0 ? "It has no items. You can't undo this." : `Its ${count === 1 ? "item is" : `${String(count)} items are`} kept and moved to Personal. You can't undo this.`}
        confirm="Delete vault"
        onConfirm={() => {
          if (deleting !== null) void call("deleteVault", { id: deleting.id }).catch((e: unknown) => toast(errorText(e), "error"));
          setDeleting(null);
        }}
        onCancel={() => setDeleting(null)}
      />
    </div>
  );
}

function VaultNameDialog({ vault, onClose }: { vault: ItemVault | null; onClose: (id: string | null) => void }) {
  const { call } = useApp();
  const [name, setName] = useState(vault?.name ?? "");
  const [error, setError] = useState<string | null>(null);
  const save = async () => {
    try {
      onClose(await call("saveVault", { id: vault?.id ?? null, name }));
    } catch (e) {
      setError(errorText(e));
    }
  };
  return (
    <Modal open onOpenChange={(o) => !o && onClose(null)} title={vault === null ? "New vault" : "Rename vault"} description="A vault groups items that belong together, such as Work or Family.">
      <form
        onSubmit={(e) => {
          e.preventDefault();
          if (name.trim() !== "") void save();
        }}
      >
        <TextField label="Name" value={name} onChange={(e) => setName(e.target.value)} maxLength={50} autoFocus autoComplete="off" />
        {error !== null && <Banner tone="danger">{error}</Banner>}
        <Actions>
          <Button onClick={() => onClose(null)}>Cancel</Button>
          <Button variant="primary" type="submit" disabled={name.trim() === ""}>
            {vault === null ? "Create vault" : "Rename vault"}
          </Button>
        </Actions>
      </form>
    </Modal>
  );
}

/** "Move to vault", a part of the item's menu. Nothing until there is a second vault. */
export function MoveToVault({ id, vaultId }: { id: string; vaultId: string | null }) {
  const { vaults, call, toast } = useApp();
  if (vaults.length === 0) return null;
  const move = (to: string | null, name: string) =>
    void call("moveItem", { id, vaultId: to })
      .then(() => toast(`Moved to ${name}`, "ok"))
      .catch((e: unknown) => toast(errorText(e), "error"));
  return (
    <Menu.Sub>
      <Menu.SubTrigger className={css.menuItem}>
        <MoveIcon size={16} aria-hidden="true" /> Move to vault
      </Menu.SubTrigger>
      <Menu.Portal>
        <Menu.SubContent className={css.menu}>
          {[{ id: null, name: PERSONAL }, ...vaults].map((v) => (
            <Menu.Item key={v.id ?? ""} className={css.menuItem} disabled={v.id === vaultId} onSelect={() => move(v.id, v.name)}>
              {v.name}
            </Menu.Item>
          ))}
        </Menu.SubContent>
      </Menu.Portal>
    </Menu.Sub>
  );
}
