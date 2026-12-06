-- Schema v2: jaarovergang via klasmapping. Eén rij per leerling per schooljaar; voorkomt dubbel doorschuiven.
CREATE TABLE promotions (
    internal_number TEXT NOT NULL REFERENCES students (internal_number),
    school_year     TEXT NOT NULL,                -- bv. 2027-2028
    from_class      TEXT NOT NULL,
    to_class        TEXT,                         -- NULL bij Pending en Graduated
    status          TEXT NOT NULL CHECK (status IN ('Pending', 'Promoted', 'Repeated', 'Graduated')),
    run_id          TEXT NOT NULL REFERENCES runs (run_id),
    updated_at      TEXT NOT NULL,
    PRIMARY KEY (internal_number, school_year)
);
CREATE INDEX ix_promotions_run ON promotions (run_id);
