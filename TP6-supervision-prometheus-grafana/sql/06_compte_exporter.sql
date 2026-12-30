DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname = 'nova_exporter'
    ) THEN
        CREATE ROLE nova_exporter
            WITH LOGIN
            NOSUPERUSER
            NOCREATEDB
            NOCREATEROLE
            NOREPLICATION;
    END IF;
END
$$;

GRANT CONNECT ON DATABASE nova_services TO nova_exporter;

GRANT pg_monitor TO nova_exporter;

ALTER ROLE nova_exporter
SET search_path = pg_catalog;
