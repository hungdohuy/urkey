import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { App } from "./App";
import { CoreError, type CoreClient } from "./core/client";
import { fakeClient } from "./test-fake-client";

/** The vault's own address; the homepage in front of it is tested in landing/Landing.test.tsx. */
beforeEach(() => history.replaceState(null, "", "/#vault"));

describe("onboarding", () => {
  it("offers sign in, setup and recovery", async () => {
    render(<App client={fakeClient()} />);
    expect(await screen.findByRole("heading", { name: "Sign in on this device" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "First time? Use a setup code" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Use a Recovery Key" })).toBeInTheDocument();
  });

  it("creates a vault and holds the Emergency Kit until confirmed", async () => {
    render(<App client={fakeClient()} />);
    fireEvent.click(await screen.findByRole("button", { name: "First time? Use a setup code" }));
    fireEvent.change(await screen.findByLabelText("Email"), { target: { value: "a@example.test" } });
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    fireEvent.change(screen.getByLabelText("Master password"), { target: { value: "correct horse battery" } });
    fireEvent.change(screen.getByLabelText("Repeat master password"), { target: { value: "correct horse battery" } });
    fireEvent.click(screen.getByRole("button", { name: "Create vault" }));
    const kit = await screen.findByRole("region", { name: "Emergency Kit" });
    expect(within(kit).getByTestId("kit-recovery-key").textContent).toMatch(/^UKR1-/);
    const open = screen.getByRole("button", { name: "Open my vault" });
    expect(open).toBeDisabled();
    fireEvent.change(screen.getByLabelText(/last 4 characters/), { target: { value: "PQRS" } });
    expect(open).toBeDisabled(); // wrong
    fireEvent.change(screen.getByLabelText(/last 4 characters/), { target: { value: "qrs7" } });
    fireEvent.click(open);
    expect(await screen.findByText("Your vault is empty")).toBeInTheDocument();
  });
});

describe("onboarding on a server with setup codes (ADR 0027 §4)", () => {
  it("asks for a code only if the server wants one", async () => {
    const { unmount } = render(<App client={fakeClient({}, { accountCreation: "setup_code" })} />);
    fireEvent.click(await screen.findByRole("button", { name: "First time? Use a setup code" }));
    expect(await screen.findByLabelText("Setup code")).toBeInTheDocument();
    unmount();
    render(<App client={fakeClient({}, { accountCreation: "open" })} />);
    fireEvent.click(await screen.findByRole("button", { name: "First time? Use a setup code" }));
    expect(await screen.findByRole("heading", { name: "Create your vault" })).toBeInTheDocument();
    expect(screen.queryByLabelText("Setup code")).toBeNull();
  });

  it("sends the setup code with the new account and reports a refused code on the first step", async () => {
    const client = fakeClient({}, { accountCreation: "setup_code" });
    render(<App client={client} />);
    fireEvent.click(await screen.findByRole("button", { name: "First time? Use a setup code" }));
    expect(await screen.findByRole("heading", { name: "Set up your account" })).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText("Email"), { target: { value: "a@example.test" } });
    const cont = screen.getByRole("button", { name: "Continue" });
    expect(cont).toBeDisabled(); // no code yet
    fireEvent.change(screen.getByLabelText("Setup code"), { target: { value: "ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-Z" } });
    fireEvent.click(cont);
    fireEvent.change(screen.getByLabelText("Master password"), { target: { value: "correct horse battery" } });
    fireEvent.change(screen.getByLabelText("Repeat master password"), { target: { value: "correct horse battery" } });
    fireEvent.click(screen.getByRole("button", { name: "Create vault" }));
    expect(await screen.findByText(/didn't accept that setup code/)).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText("Setup code"), { target: { value: "ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z" } });
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    fireEvent.change(screen.getByLabelText("Master password"), { target: { value: "correct horse battery" } });
    fireEvent.change(screen.getByLabelText("Repeat master password"), { target: { value: "correct horse battery" } });
    fireEvent.click(screen.getByRole("button", { name: "Create vault" }));
    expect(await screen.findByRole("region", { name: "Emergency Kit" })).toBeInTheDocument();
    expect(client.lastSetupCode()).toBe("ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z");
  });
});

describe("start failure", () => {
  it.each([
    ["start_wasm", /blocks WebAssembly/],
    ["start_storage", /doesn't let UrKey store data/],
    ["start_saved_vault", /can't read the vault saved in this browser. Nothing was deleted/],
    ["error", /Reload the page/],
  ])("says why UrKey didn't start: %s", async (code, text) => {
    const client: CoreClient = { call: () => Promise.reject(new CoreError(code)), subscribe: () => () => undefined, close: () => undefined };
    render(<App client={client} />);
    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent("UrKey couldn't start.");
    expect(alert).toHaveTextContent(text);
  });
});

describe("the browser's Back", () => {
  const back = () => {
    history.replaceState(null, "", "/");
    fireEvent.popState(window);
  };
  it("leaves the lock screen for the homepage, but not an open vault", async () => {
    const locked = render(<App client={fakeClient({ phase: "locked", email: "a@example.test" })} />);
    await screen.findByRole("heading", { name: "Your vault is locked" });
    back();
    expect(await screen.findByRole("heading", { name: "Open your vault" })).toBeInTheDocument();
    locked.unmount();
    history.replaceState(null, "", "/#vault");
    render(<App client={fakeClient({ phase: "unlocked", email: "a@example.test" })} />);
    await screen.findByText("Your vault is empty");
    back();
    expect(screen.getByText("Your vault is empty")).toBeInTheDocument();
    expect(location.hash).toBe("#vault");
  });
});

describe("lock screen", () => {
  it("shows one generic message for a wrong password", async () => {
    render(<App client={fakeClient({ phase: "locked", email: "a@example.test" })} />);
    fireEvent.change(await screen.findByLabelText("Master password"), { target: { value: "nope" } });
    fireEvent.click(screen.getByRole("button", { name: "Unlock" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Couldn't unlock. Check your master password");
  });
});

describe("vault", () => {
  async function unlockedWithLogin() {
    const client = fakeClient({ phase: "unlocked", email: "a@example.test" });
    client.items.set("item1", { schema: 1, type: "login", title: "Example", tags: ["work"], notes: "", fields: { username: "alice", password: "s3cret!", urls: [{ url: "https://example.com", label: "website" }] } });
    render(<App client={client} />);
    await screen.findByRole("option", { name: /Example/ });
    return client;
  }

  it("lists items and masks the password until revealed", async () => {
    await unlockedWithLogin();
    fireEvent.click(screen.getByRole("option", { name: /Example/ }));
    expect(await screen.findByRole("heading", { name: "Example" })).toBeInTheDocument();
    expect(screen.getByLabelText("Password, hidden")).toHaveTextContent("••••••••");
    expect(screen.queryByText("s3cret!")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Reveal password" }));
    await waitFor(() => expect(screen.getByText("3").closest("span")?.parentElement?.textContent).toBe("s3cret!"));
  });

  it("a copy lights up its field instead of showing a message", async () => {
    sessionStorage.setItem("urkey-clipboard-note", "1");
    const writeText = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, "clipboard", { value: { writeText }, configurable: true });
    await unlockedWithLogin();
    fireEvent.click(screen.getByRole("option", { name: /Example/ }));
    fireEvent.click(await screen.findByRole("button", { name: "Copy password" }));
    const said = await screen.findByText("Password copied");
    expect(writeText).toHaveBeenCalledWith("s3cret!");
    expect(said).toHaveAttribute("role", "status");
    expect(said.closest("article")).not.toBeNull(); // in the item, not a toast
    fireEvent.keyDown(window, { key: "u" });
    expect((await screen.findByText("Username copied")).closest("article")).not.toBeNull();
    expect(screen.queryByText("Password copied")).toBeNull();
  });

  it("shows the real host of a web address", async () => {
    const client = fakeClient({ phase: "unlocked", email: "a@example.test" });
    client.items.set("item1", { schema: 1, type: "login", title: "Tricky", tags: ["work"], notes: "", fields: { username: "a", urls: [{ url: "https://bank.example@evil.example/bank.example", label: "website" }] } });
    render(<App client={client} />);
    fireEvent.click(await screen.findByRole("option", { name: /Tricky/ }));
    expect((await screen.findByText("evil.example")).tagName).toBe("STRONG");
    expect(screen.getByText("work", { selector: "li" })).toBeInTheDocument();
  });

  it("without an open item it shows what is in the vault", async () => {
    await unlockedWithLogin();
    expect(screen.getByRole("heading", { name: "1 item in All vaults" })).toBeInTheDocument();
    const page = within(screen.getByRole("main"));
    fireEvent.click(page.getByRole("button", { name: /Secure Notes/ }));
    expect(screen.getByText("No items in this category")).toBeInTheDocument();
    fireEvent.click(page.getByRole("button", { name: /Example/ }));
    expect(await screen.findByRole("heading", { name: "Example" })).toBeInTheDocument();
  });

  it("folds many tags", async () => {
    const client = fakeClient({ phase: "unlocked", email: "a@example.test" });
    client.items.set("item1", { schema: 1, type: "login", title: "Example", tags: ["a", "b", "c", "d", "e", "f", "g"].map((t) => `tag-${t}`), notes: "", fields: {} });
    render(<App client={client} />);
    fireEvent.click(await screen.findByRole("button", { name: "Show all 7 tags" }));
    fireEvent.click(screen.getByRole("button", { name: /^tag-g/ }));
    fireEvent.click(screen.getByRole("button", { name: "Show fewer" }));
    expect(screen.queryByRole("button", { name: /^tag-f/ })).toBeNull();
    expect(screen.getByRole("button", { name: /^tag-g/ })).toBeInTheDocument(); // the chosen one stays
  });

  it("filters by search and focuses search with /", async () => {
    await unlockedWithLogin();
    fireEvent.keyDown(window, { key: "/" });
    await waitFor(() => expect(screen.getByLabelText("Search vault")).toHaveFocus());
    fireEvent.change(screen.getByLabelText("Search vault"), { target: { value: "nomatch" } });
    expect(screen.getByText('No items match "nomatch"')).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText("Search vault"), { target: { value: "alice" } });
    expect(screen.getByRole("option", { name: /Example/ })).toBeInTheDocument();
  });

  it("creates a login with a generated password", async () => {
    const client = await unlockedWithLogin();
    fireEvent.keyDown(window, { key: "n" });
    fireEvent.change(await screen.findByLabelText("Title"), { target: { value: "New site" } });
    fireEvent.click(screen.getByRole("button", { name: "Generate a password" }));
    fireEvent.click(await screen.findByRole("button", { name: "Use this password" }));
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect([...client.items.values()].some((i) => i.title === "New site" && i.fields["password"] === "Gen3rated-Passw0rd!")).toBe(true));
  });

  it("offers to sign an unknown device in again, then drops the notice (review N-2)", async () => {
    const client = fakeClient({ phase: "unlocked", email: "a@example.test" }, { unknownDevice: true });
    render(<App client={client} />);
    expect(await screen.findByText(/doesn.t recognise this device/)).toBeInTheDocument();
    expect(screen.getByText(/Your data on this device is kept/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Sign this device in again" }));
    await waitFor(() => expect(client.reregistered()).toBe(1));
    await waitFor(() => expect(screen.queryByText(/doesn.t recognise this device/)).not.toBeInTheDocument());
    expect(await screen.findByText(/signed in again/)).toBeInTheDocument();
  });

  it("shows no device notice when the server knows the device", async () => {
    await unlockedWithLogin();
    expect(screen.queryByText(/doesn.t recognise this device/)).not.toBeInTheDocument();
  });

  it("keeps the document title generic", async () => {
    await unlockedWithLogin();
    expect(document.title).toBe("UrKey");
    expect(document.title).not.toMatch(/Example/);
  });
});

/** docs/ux/ui-language.md §3: a question, what is lost, Cancel with the focus, and a button that names the action. */
describe("confirmation dialogs", () => {
  async function openItem(type: "login" | "ssh_key") {
    const client = fakeClient({ phase: "unlocked", email: "a@example.test" });
    client.items.set("item1", { schema: 1, type, title: "Example", tags: [], notes: "", fields: type === "login" ? { username: "alice", password: "s3cret!" } : { key_type: "ed25519", private_key: "TEST-ONLY-KEY" } });
    render(<App client={client} />);
    fireEvent.click(await screen.findByRole("option", { name: /Example/ }));
    await screen.findByRole("heading", { name: "Example" });
    return client;
  }

  it("forgetting the password asks before it removes the account from this device", async () => {
    render(<App client={fakeClient({ phase: "locked", email: "a@example.test" })} />);
    const link = await screen.findByRole("button", { name: "Forgot your password? Use your Recovery Key" });
    fireEvent.click(link);
    const dialog = await screen.findByRole("alertdialog", { name: "Remove this account from this device?" });
    expect(dialog).toHaveAccessibleDescription(/changes that did not sync are lost/);
    expect(within(dialog).getByRole("button", { name: "Cancel" })).toHaveFocus();
    fireEvent.click(within(dialog).getByRole("button", { name: "Cancel" }));
    expect(screen.getByRole("heading", { name: "Your vault is locked" })).toBeInTheDocument();
    fireEvent.click(link);
    fireEvent.click(await screen.findByRole("button", { name: "Remove and use Recovery Key" }));
    expect(await screen.findByRole("button", { name: "Use a Recovery Key" })).toBeInTheDocument();
  });

  it("deleting an item says what happens and names the action", async () => {
    const client = await openItem("login");
    fireEvent.keyDown(screen.getByRole("button", { name: "More actions" }), { key: "Enter" });
    fireEvent.click(await screen.findByRole("menuitem", { name: "Delete" }));
    const dialog = await screen.findByRole("alertdialog", { name: "Delete this item?" });
    expect(dialog).toHaveAccessibleDescription("Your other devices delete it at their next sync. You can undo this for a few seconds.");
    expect(client.items.size).toBe(1);
    fireEvent.click(within(dialog).getByRole("button", { name: "Delete item" }));
    await waitFor(() => expect(client.items.size).toBe(0));
    fireEvent.click(await screen.findByRole("button", { name: "Undo" }));
    await waitFor(() => expect(client.items.size).toBe(1));
  });

  it("a private key asks before it is shown", async () => {
    await openItem("ssh_key");
    fireEvent.click(screen.getByRole("button", { name: "Reveal private key" }));
    const dialog = await screen.findByRole("alertdialog", { name: "Reveal the private key?" });
    expect(screen.queryByText("TEST-ONLY-KEY")).toBeNull();
    fireEvent.click(within(dialog).getByRole("button", { name: "Reveal private key" }));
    expect(await screen.findByText("TEST-ONLY-KEY")).toBeInTheDocument();
  });

  it("Escape keeps the edits, and only the named button discards them", async () => {
    await openItem("login");
    fireEvent.click(screen.getByRole("button", { name: "Edit" }));
    fireEvent.change(await screen.findByLabelText("Username"), { target: { value: "bob" } });
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
    const dialog = await screen.findByRole("alertdialog", { name: "Discard your changes?" });
    fireEvent.keyDown(dialog, { key: "Escape" });
    await waitFor(() => expect(screen.queryByRole("alertdialog")).toBeNull());
    expect(screen.getByLabelText("Username")).toHaveValue("bob");
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
    fireEvent.click(await screen.findByRole("button", { name: "Discard changes" }));
    await waitFor(() => expect(screen.queryByLabelText("Username")).toBeNull());
  });
});

describe("vaults", () => {
  const login = (title: string) => ({ schema: 1, type: "login", title, tags: [], notes: "", fields: { username: "alice", password: "s3cret!" } });
  const openMenu = (name: string | RegExp) => fireEvent.keyDown(screen.getByRole("button", { name }), { key: "Enter" });

  it("a new vault is made, filled and deleted; its items stay", async () => {
    const client = fakeClient({ phase: "unlocked", email: "a@example.test" });
    client.items.set("item1", login("Mail"));
    client.items.set("item2", login("Office"));
    render(<App client={client} />);
    await screen.findByRole("option", { name: /Office/ });
    openMenu("Vault: All vaults");
    fireEvent.click(await screen.findByRole("menuitem", { name: "New vault…" }));
    fireEvent.change(await screen.findByLabelText("Name"), { target: { value: "Work" } });
    fireEvent.click(screen.getByRole("button", { name: "Create vault" }));
    await screen.findByRole("button", { name: "Vault: Work" });
    expect(screen.queryByRole("option", { name: /Office/ })).toBeNull();

    await client.call("moveItem", { id: "item2", vaultId: "vault1" });
    fireEvent.click(await screen.findByRole("option", { name: /Office/ }));
    expect(screen.queryByRole("option", { name: /Mail/ })).toBeNull();
    expect(await screen.findByText("Login · Work")).toBeInTheDocument();

    // A new item starts in the vault that is shown.
    openMenu("New item");
    fireEvent.click(await screen.findByRole("menuitem", { name: "Login" }));
    expect(await screen.findByRole("combobox", { name: "Vault" })).toHaveDisplayValue("Work");
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));

    openMenu("Vault: Work");
    fireEvent.click(await screen.findByRole("menuitem", { name: "Delete vault" }));
    const dialog = await screen.findByRole("alertdialog", { name: "Delete the vault “Work”?" });
    expect(dialog).toHaveAccessibleDescription("Its item is kept and moved to Personal. You can't undo this.");
    fireEvent.click(within(dialog).getByRole("button", { name: "Delete vault" }));
    await screen.findByRole("button", { name: "Vault: All vaults" });
    expect(await screen.findByRole("option", { name: /Office/ })).toBeInTheDocument();
  });
});
