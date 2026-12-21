-- Schema v3: gebruikers van de webinterface en wie een run startte.
-- password_hash bevat algoritme, iteraties en salt. session_version stijgt bij een nieuw wachtwoord of (de)activeren: open sessies vervallen dan.
CREATE TABLE web_users (
    user_id         INTEGER PRIMARY KEY AUTOINCREMENT,
    username        TEXT NOT NULL COLLATE NOCASE UNIQUE,
    display_name    TEXT NOT NULL,
    role            TEXT NOT NULL CHECK (role IN ('Beheerder', 'Medewerker')),
    password_hash   TEXT NOT NULL,
    active          INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
    must_change     INTEGER NOT NULL DEFAULT 0 CHECK (must_change IN (0, 1)),
    failed_attempts INTEGER NOT NULL DEFAULT 0,
    locked_until    TEXT,                         -- ISO 8601 UTC
    session_version INTEGER NOT NULL DEFAULT 1,
    last_login_at   TEXT,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL
);
ALTER TABLE runs ADD COLUMN initiator TEXT;       -- NULL = onbekend (runs van voor v3)
