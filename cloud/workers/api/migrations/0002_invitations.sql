-- Admin-created users (ADR 0027 §4): one row per invitation. The setup code itself is never
-- stored, only its SHA-256 (hex of the normalized code). A code works once and expires.
CREATE TABLE invitations (
  code_hash   TEXT PRIMARY KEY,
  email       TEXT NOT NULL,
  created_at  INTEGER NOT NULL,
  expires_at  INTEGER NOT NULL,
  used_at     INTEGER,
  account_id  BLOB
);
CREATE INDEX invitations_email ON invitations(email);
