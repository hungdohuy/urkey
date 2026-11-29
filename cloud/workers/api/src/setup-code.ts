/**
 * Setup codes for admin-created users (ADR 0027 §4). A code is 128 random bits written as 26
 * RFC 4648 base32 characters, shown in groups; only SHA-256 of the normalized code is stored.
 * `admin/invitations.mjs` implements the same rules for the admin tool (checked by a test).
 */
import { sha256 } from "./crypto";

const CODE = /^[A-Z2-7]{26}$/;

/** Upper-cases and drops spaces and dashes; `null` if it is not a well-formed code. */
export function normalizeSetupCode(input: unknown): string | null {
  if (typeof input !== "string" || input.length > 64) return null;
  const c = input.replaceAll(/[\s-]/g, "").toUpperCase();
  return CODE.test(c) ? c : null;
}

export async function setupCodeHash(normalized: string): Promise<string> {
  const h = await sha256(new TextEncoder().encode(normalized));
  return Array.from(h, (b) => b.toString(16).padStart(2, "0")).join("");
}

export type AccountCreation = "setup_code" | "open";

/** Anything but an explicit `open` means setup codes are required (fail closed). */
export function accountCreationMode(value: string | undefined): AccountCreation {
  return value === "open" ? "open" : "setup_code";
}
