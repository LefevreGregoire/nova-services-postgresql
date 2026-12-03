-- =====================================================================
-- TP2 — Sécuriser les accès à PostgreSQL avec les rôles et les permissions
-- Base : nova_services — Connexion : nova_admin
-- Script sans mot de passe : ils sont définis à part (pgAdmin ou \password).
-- À exécuter une seule fois (CREATE ROLE échoue si le rôle existe déjà).
-- =====================================================================

-- ---------------------------------------------------------------------
-- Étape 2 — Groupes (NOLOGIN) et comptes (LOGIN)
-- ---------------------------------------------------------------------
CREATE ROLE nova_lecture NOLOGIN;
CREATE ROLE nova_application NOLOGIN;

CREATE ROLE alice_analyste
    LOGIN
    INHERIT
    NOSUPERUSER
    NOCREATEDB
    NOCREATEROLE
    NOREPLICATION
    NOBYPASSRLS;

CREATE ROLE nova_app
    LOGIN
    INHERIT
    NOSUPERUSER
    NOCREATEDB
    NOCREATEROLE
    NOREPLICATION
    NOBYPASSRLS;

-- ---------------------------------------------------------------------
-- Étape 3 — Affectation des comptes aux groupes (RBAC)
-- ---------------------------------------------------------------------
GRANT nova_lecture TO alice_analyste;
GRANT nova_application TO nova_app;

-- ---------------------------------------------------------------------
-- Étape 4 — Accès à la base et aux schémas
-- 4.1 Retirer les accès implicites de PUBLIC
-- ---------------------------------------------------------------------
REVOKE ALL PRIVILEGES ON DATABASE nova_services FROM PUBLIC;
REVOKE ALL PRIVILEGES ON SCHEMA ventes FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA ventes FROM PUBLIC;

-- 4.2 Autoriser les groupes nécessaires
GRANT CONNECT ON DATABASE nova_services TO nova_lecture, nova_application;
GRANT USAGE ON SCHEMA ventes TO nova_lecture, nova_application;

-- ---------------------------------------------------------------------
-- Étape 5 — Permissions métier
-- 5.1 Consultation des quatre tables
-- ---------------------------------------------------------------------
GRANT SELECT
ON TABLE
    ventes.clients,
    ventes.produits,
    ventes.commandes,
    ventes.lignes_commande
TO nova_lecture, nova_application;

-- 5.2 Insertions nécessaires à l'application (pas de nouveaux produits)
GRANT INSERT
ON TABLE
    ventes.clients,
    ventes.commandes,
    ventes.lignes_commande
TO nova_application;

-- 5.3 Modifications limitées à certaines colonnes
GRANT UPDATE (stock) ON TABLE ventes.produits TO nova_application;
GRANT UPDATE (statut) ON TABLE ventes.commandes TO nova_application;

-- Note : les clés primaires utilisent GENERATED ALWAYS AS IDENTITY,
-- aucun droit sur les séquences n'est donc nécessaire pour INSERT.
