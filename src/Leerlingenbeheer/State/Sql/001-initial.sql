-- Schema v1. Nieuwe wijzigingen = nieuw bestand 002-*.sql (nooit bestaande aanpassen).
CREATE TABLE students (
    internal_number TEXT PRIMARY KEY,
    first_name      TEXT NOT NULL,
    last_name       TEXT NOT NULL,
    class_code      TEXT NOT NULL,
    group_code      TEXT NOT NULL DEFAULT '',
    birth_date      TEXT,                         -- yyyy-MM-dd
    status          TEXT NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Left')),
    created_at      TEXT NOT NULL,                -- ISO 8601 UTC
    updated_at      TEXT NOT NULL
);

CREATE TABLE accounts (
    internal_number TEXT NOT NULL REFERENCES students (internal_number),
    provider        TEXT NOT NULL,
    username        TEXT NOT NULL,
    class_code      TEXT NOT NULL,
    enabled         INTEGER NOT NULL CHECK (enabled IN (0, 1)),
    updated_at      TEXT NOT NULL,
    PRIMARY KEY (internal_number, provider)
);
CREATE UNIQUE INDEX ux_accounts_provider_username ON accounts (provider, username COLLATE NOCASE);

CREATE TABLE runs (
    run_id      TEXT PRIMARY KEY,
    kind        TEXT NOT NULL,
    what_if     INTEGER NOT NULL CHECK (what_if IN (0, 1)),
    status      TEXT NOT NULL DEFAULT 'Running' CHECK (status IN ('Running', 'Succeeded', 'PartiallyFailed', 'Failed')),
    started_at  TEXT NOT NULL,
    finished_at TEXT
);

-- Geen wachtwoorden of andere persoonsgegevens dan het internnummer in de audit.
CREATE TABLE audit (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id    TEXT NOT NULL REFERENCES runs (run_id),
    timestamp TEXT NOT NULL,
    provider  TEXT NOT NULL,
    operation TEXT NOT NULL,
    target    TEXT NOT NULL,
    status    TEXT NOT NULL,
    message   TEXT
);
CREATE INDEX ix_audit_run ON audit (run_id);
CREATE INDEX ix_audit_target ON audit (target);
