// Types for invitations.mjs (used by the Worker tests).
export declare const DAY_MS: number;
export declare const DEFAULT_TTL_DAYS: number;
export declare function newSetupCode(): string;
export declare function normalizeSetupCode(input: unknown): string | null;
export declare function setupCodeHash(normalized: string | null): Promise<string>;
export declare function normalizeEmail(email: unknown): string;
export interface Statement {
  sql: string;
  params: (string | number)[];
}
export interface Plan {
  statements: Statement[];
  code?: string;
  email?: string;
  expiresAt?: number;
  check?: Statement | null;
}
export declare function plan(op: string, email?: string, now?: number, ttlDays?: number): Promise<Plan>;
export declare function formatList(rows: { email: string; created_at: number; expires_at: number; used_at: number | null }[], now?: number): string;
