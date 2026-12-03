CREATE ROLE nova_monitor
    LOGIN
    INHERIT
    NOSUPERUSER
    NOCREATEDB
    NOCREATEROLE
    NOREPLICATION
    NOBYPASSRLS;

GRANT CONNECT
ON DATABASE nova_services
TO nova_monitor;

GRANT pg_monitor
TO nova_monitor;
