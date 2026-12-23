-- Schema v5: elke leerling krijgt een eigen nummer van dit programma (L00001), met daarnaast de ID's van elk platform.
-- accounts.external_id = ID op dat platform (AD: objectGUID, Graph: object-ID, Smartschool: gebruikersnaam). NULL = nog op te zoeken.
ALTER TABLE accounts ADD COLUMN external_id TEXT;

-- ID's uit bronnen zonder account: nu het nummer uit de leerlingenlijst ('Lijst'), later bv. WISA.
CREATE TABLE student_ids (
    source          TEXT NOT NULL,
    external_id     TEXT NOT NULL COLLATE NOCASE,
    internal_number TEXT NOT NULL REFERENCES students (internal_number),
    updated_at      TEXT NOT NULL,
    PRIMARY KEY (source, external_id),
    UNIQUE (source, internal_number)
);

-- Het nummer uit de lijst was tot nu de sleutel: vervangen door een eigen nummer, en als lijstnummer bewaren.
PRAGMA defer_foreign_keys = ON;
CREATE TEMP TABLE number_map AS
    SELECT internal_number AS old, 'L' || printf('%05d', row_number() OVER (ORDER BY created_at, internal_number)) AS new FROM students;
CREATE UNIQUE INDEX temp.ix_number_map ON number_map (old);
INSERT INTO student_ids (source, external_id, internal_number, updated_at)
    SELECT 'Lijst', old, new, strftime('%Y-%m-%dT%H:%M:%fZ', 'now') FROM number_map;
UPDATE accounts   SET internal_number = (SELECT new FROM number_map WHERE old = internal_number);
UPDATE promotions SET internal_number = (SELECT new FROM number_map WHERE old = internal_number);
UPDATE audit      SET target = (SELECT new FROM number_map WHERE old = target)
    WHERE operation <> 'EnsureClass' AND target IN (SELECT old FROM number_map);
UPDATE students   SET internal_number = (SELECT new FROM number_map WHERE old = internal_number);
DROP TABLE number_map;
