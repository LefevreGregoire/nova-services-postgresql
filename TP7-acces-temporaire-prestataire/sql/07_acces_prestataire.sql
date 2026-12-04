CREATE SCHEMA diagnostic_prestataire
    AUTHORIZATION nova_admin;

REVOKE ALL ON SCHEMA diagnostic_prestataire FROM PUBLIC;

CREATE VIEW diagnostic_prestataire.etat_tables AS
SELECT
    schemaname,
    relname AS table_nom,
    n_live_tup AS lignes_estimees,
    n_dead_tup AS lignes_mortes_estimees,
    last_analyze,
    last_autoanalyze,
    last_vacuum,
    last_autovacuum
FROM pg_catalog.pg_stat_user_tables
WHERE schemaname = 'ventes';

REVOKE ALL
    ON diagnostic_prestataire.etat_tables
    FROM PUBLIC;

CREATE ROLE nova_diagnostic_temp NOLOGIN;

GRANT CONNECT
    ON DATABASE nova_services
    TO nova_diagnostic_temp;

GRANT USAGE
    ON SCHEMA diagnostic_prestataire
    TO nova_diagnostic_temp;

GRANT SELECT
    ON diagnostic_prestataire.etat_tables
    TO nova_diagnostic_temp;

CREATE ROLE presta_lea_martin
    WITH
    NOLOGIN
    INHERIT
    NOSUPERUSER
    NOCREATEDB
    NOCREATEROLE
    NOREPLICATION
    NOBYPASSRLS
    CONNECTION LIMIT 2;

GRANT nova_diagnostic_temp TO presta_lea_martin;

ALTER ROLE presta_lea_martin
    SET log_statement = 'all';

DO $$
BEGIN
    EXECUTE format(
        'ALTER ROLE presta_lea_martin LOGIN VALID UNTIL %L',
        clock_timestamp() + interval '10 minutes'
    );
END
$$;
