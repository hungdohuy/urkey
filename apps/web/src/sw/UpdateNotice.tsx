import type { UpdateInfo } from "./register";

/** What the update banner says and offers (R-SEC-12). */
export function UpdateNotice({ update }: { update: UpdateInfo }) {
  if (update.step === "held")
    return (
      <span>
        The new version is ready, but your browser is still using the old one. To finish, <strong>close every UrKey tab and window</strong>, then open UrKey again.
      </span>
    );
  return (
    <>
      <span>
        A new version of UrKey&apos;s code is available (release <code>{update.release.slice(0, 12)}</code>). Check it matches the published release hash before updating.
      </span>
      <button type="button" onClick={update.activate} disabled={update.step === "switching"}>
        {update.step === "switching" ? "Updating…" : "Update now"}
      </button>
    </>
  );
}
