-- Schema v4: extensies en geheimen die via de webinterface beheerd worden, met logboek.
-- extensions gaat voor op een blok met dezelfde naam in school.psd1. secrets.value is versleuteld; de sleutel staat naast school.psd1.
CREATE TABLE extensions (
    name       TEXT PRIMARY KEY COLLATE NOCASE,
    type       TEXT NOT NULL,
    enabled    INTEGER NOT NULL CHECK (enabled IN (0, 1)),
    settings   TEXT NOT NULL,          -- JSON, zonder geheimen
    updated_at TEXT NOT NULL,
    updated_by TEXT
);
CREATE TABLE secrets (
    provider   TEXT NOT NULL COLLATE NOCASE,
    key        TEXT NOT NULL COLLATE NOCASE,
    value      TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    updated_by TEXT,
    PRIMARY KEY (provider, key)
);
CREATE TABLE settings_log (
    log_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    logged_at TEXT NOT NULL,
    username  TEXT,
    provider  TEXT NOT NULL,
    action    TEXT NOT NULL             -- nooit een waarde van een geheim
);
