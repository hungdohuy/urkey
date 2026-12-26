-- Open setup codes (ADR 0027 §4a): not tied to an email, limited by the number of accounts made
-- with them, no end date. Only the SHA-256 of a code is stored, as for `invitations`.
CREATE TABLE open_codes (
  code_hash    TEXT PRIMARY KEY,
  max_accounts INTEGER NOT NULL CHECK (max_accounts >= 1),
  created_at   INTEGER NOT NULL,
  cancelled_at INTEGER
);
-- One row per account made with an open code; the count of a code's rows is its use.
CREATE TABLE open_code_uses (
  account_id BLOB PRIMARY KEY,
  code_hash  TEXT NOT NULL,
  used_at    INTEGER NOT NULL
);
CREATE INDEX open_code_uses_code ON open_code_uses(code_hash);
