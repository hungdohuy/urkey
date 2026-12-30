/**
 * The colour of the letter tile of a login without an icon: the same title has the same colour on every device, web and apps.
 * FNV-1a over the lower-cased, trimmed title, exactly as `LetterIcon` in UrkeyKit does it.
 */
const TINTS = ["var(--type-login)", "var(--type-note)", "var(--type-ssh)", "var(--ok)", "var(--type-unknown)"] as const; // no red: it would read as an error

export function letterTintIndex(title: string): number {
  let hash = 0xcbf29ce484222325n;
  for (const byte of new TextEncoder().encode(title.trim().toLowerCase())) hash = BigInt.asUintN(64, (hash ^ BigInt(byte)) * 0x100000001b3n);
  return Number(hash % BigInt(TINTS.length));
}

export function letterTint(title: string): string {
  return TINTS[letterTintIndex(title)] ?? TINTS[0];
}

/** The first letter or digit of the title, or null when there is none (the type icon is shown then). */
export function tileLetter(title: string): string | null {
  const first = /[\p{L}\p{N}]/u.exec(title)?.[0];
  return first === undefined ? null : (Array.from(first.toUpperCase())[0] ?? null);
}
