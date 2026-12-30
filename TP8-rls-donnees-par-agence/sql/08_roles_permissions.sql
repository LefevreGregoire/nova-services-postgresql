CREATE ROLE rls_commercial NOLOGIN;

CREATE ROLE rls_alice_bordeaux
    WITH LOGIN INHERIT
    NOSUPERUSER NOCREATEDB NOCREATEROLE
    NOREPLICATION NOBYPASSRLS;

CREATE ROLE rls_bob_lyon
    WITH LOGIN INHERIT
    NOSUPERUSER NOCREATEDB NOCREATEROLE
    NOREPLICATION NOBYPASSRLS;

CREATE ROLE rls_chloe_paris
    WITH LOGIN INHERIT
    NOSUPERUSER NOCREATEDB NOCREATEROLE
    NOREPLICATION NOBYPASSRLS;

GRANT rls_commercial TO
    rls_alice_bordeaux,
    rls_bob_lyon,
    rls_chloe_paris;

INSERT INTO atelier_rls.affectations (utilisateur, agence_id)
VALUES
    ('rls_alice_bordeaux', 1),
    ('rls_bob_lyon', 2),
    ('rls_chloe_paris', 3);

REVOKE ALL ON ALL TABLES IN SCHEMA atelier_rls FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA atelier_rls FROM PUBLIC;

GRANT CONNECT ON DATABASE nova_services
    TO rls_commercial;

GRANT USAGE ON SCHEMA atelier_rls
    TO rls_commercial;

GRANT SELECT ON atelier_rls.agences
    TO rls_commercial;

GRANT SELECT ON atelier_rls.affectations
    TO rls_commercial;

GRANT SELECT, INSERT, UPDATE ON atelier_rls.clients
    TO rls_commercial;

GRANT USAGE ON SEQUENCE atelier_rls.clients_id_seq
    TO rls_commercial;
