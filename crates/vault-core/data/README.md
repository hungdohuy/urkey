# Data files

`eff_large_wordlist.txt` — the EFF Large Wordlist for passphrases (7,776 words, one per line,
in dice order 11111–66666), by the Electronic Frontier Foundation, licensed under
[CC BY 3.0 US](https://creativecommons.org/licenses/by/3.0/us/).
Source: <https://www.eff.org/dice>. Taken from the `eff-wordlist` 1.0.3 crate and checked:
7,776 unique entries, complete dice index, first word "abacus", last word "zoom".

`public_suffix_list.dat` — the Mozilla Public Suffix List (ICANN and private sections), used by
`domain.rs` for AutoFill matching (ADR 0022 "Matching", Q-N4-6). Source:
<https://publicsuffix.org/list/public_suffix_list.dat>, downloaded 2026-11-28; the file's own header
says `VERSION: 2026-11-26_18-39-01_UTC`, `COMMIT: 88b076a1fb2ae58cd2a6959d570f075e04d21867`. Licensed
[MPL-2.0](https://mozilla.org/MPL/2.0/), included unmodified (file-level copyleft; the licence text
is in the file header). `cargo deny` does not see data files, so this note is the licence record.
To update: download again, replace the file, update the date here, run `cargo test -p vault-core`.

`test_psl.txt` — the official Public Suffix List test vectors (`checkPublicSuffix(input, expected)`),
public domain (CC0), downloaded 2026-11-28 from
<https://raw.githubusercontent.com/publicsuffix/list/main/tests/test_psl.txt>.
