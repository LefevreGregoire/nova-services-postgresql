-- =====================================================================
-- TP5 — Superviser PostgreSQL et traiter un incident
-- Base : nova_services — Connexion : nova_admin
-- Création du compte de supervision. Script SANS mot de passe :
-- il est défini à part (pgAdmin > Login/Group Roles > Definition, ou \password).
-- =====================================================================

CREATE ROLE nova_monitor
    LOGIN
    INHERIT
    NOSUPERUSER
    NOCREATEDB
    NOCREATEROLE
    NOREPLICATION
    NOBYPASSRLS;

-- Droit de se connecter à la base observée
GRANT CONNECT
ON DATABASE nova_services
TO nova_monitor;

-- Rôle prédéfini : lecture des vues et fonctions de statistiques
-- (pg_stat_activity complet, tailles, etc.), sans accès aux tables métier.
GRANT pg_monitor
TO nova_monitor;
