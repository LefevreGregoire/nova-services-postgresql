-- =====================================================================
-- TP1 — Requêtes réalisées pendant le TP (base nova_services, nova_admin)
-- Dans pgAdmin : sélectionner la requête voulue avant de l'exécuter.
-- =====================================================================

-- Étape 7 — Consulter les données
-- 10.1 à 10.5
SELECT id, nom, email, ville
FROM ventes.clients
ORDER BY id;

SELECT nom, email
FROM ventes.clients
WHERE ville = 'Bordeaux'
ORDER BY nom;

SELECT nom, prix, stock
FROM ventes.produits
ORDER BY prix DESC;

SELECT
    co.id AS numero_commande,
    cl.nom AS client,
    co.date_commande,
    co.statut
FROM ventes.commandes AS co
JOIN ventes.clients AS cl
    ON cl.id = co.client_id
ORDER BY co.id;

SELECT
    co.id AS numero_commande,
    cl.nom AS client,
    SUM(lc.quantite * lc.prix_unitaire) AS montant
FROM ventes.commandes AS co
JOIN ventes.clients AS cl
    ON cl.id = co.client_id
JOIN ventes.lignes_commande AS lc
    ON lc.commande_id = co.id
GROUP BY co.id, cl.nom
ORDER BY co.id;

-- Mini-exercice : produits dont le stock est inférieur à 35
SELECT nom, prix, stock
FROM ventes.produits
WHERE stock < 35
ORDER BY stock;

-- Étape 8 — Ajouter un client et une commande
INSERT INTO ventes.clients (nom, email, ville)
VALUES ('Farid Moreau', 'farid@example.com', 'Toulouse')
RETURNING id, nom, email;

INSERT INTO ventes.commandes (client_id, statut)
SELECT id, 'en_attente'
FROM ventes.clients
WHERE email = 'farid@example.com'
RETURNING id, client_id, statut;

SELECT co.id, cl.nom, co.statut
FROM ventes.commandes AS co
JOIN ventes.clients AS cl
    ON cl.id = co.client_id
WHERE cl.email = 'farid@example.com';

-- Mini-exercice : ajouter deux claviers à la commande de Farid
-- 1) identifiant de la commande
SELECT co.id AS commande_id
FROM ventes.commandes AS co
JOIN ventes.clients AS cl ON cl.id = co.client_id
WHERE cl.email = 'farid@example.com';
-- 2) identifiant du clavier
SELECT id AS produit_id, prix
FROM ventes.produits
WHERE nom = 'Clavier';
-- 3) insertion de la ligne, sans supposer les identifiants
INSERT INTO ventes.lignes_commande (commande_id, produit_id, quantite, prix_unitaire)
SELECT co.id, p.id, 2, 49.90
FROM ventes.commandes AS co
JOIN ventes.clients AS cl ON cl.id = co.client_id
CROSS JOIN ventes.produits AS p
WHERE cl.email = 'farid@example.com'
  AND p.nom = 'Clavier'
RETURNING commande_id, produit_id, quantite, prix_unitaire;
-- 4) relancer le calcul des montants (requête 10.5) : 99.80 attendu

-- Étape 9 — Tests d'intégrité (erreurs attendues, un test à la fois, Auto-commit activé)
INSERT INTO ventes.produits (nom, prix, stock)
VALUES ('Produit incorrect', -10.00, 5);

INSERT INTO ventes.clients (nom, email, ville)
VALUES ('Autre Alice', 'alice@example.com', 'Lille');

INSERT INTO ventes.commandes (client_id, statut)
VALUES (999999, 'en_attente');

DELETE FROM ventes.clients
WHERE email = 'alice@example.com';

-- Étape 10 — Annuler une modification (même onglet Query Tool)
SELECT nom, stock FROM ventes.produits WHERE nom = 'Clavier';

BEGIN;

UPDATE ventes.produits
SET stock = stock - 2
WHERE nom = 'Clavier';

SELECT nom, stock FROM ventes.produits WHERE nom = 'Clavier';

ROLLBACK;

SELECT nom, stock FROM ventes.produits WHERE nom = 'Clavier';

-- Étape 11 — Contrôles d'administration
SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema = 'ventes'
  AND table_type = 'BASE TABLE'
ORDER BY table_name;

SELECT
    current_database() AS base,
    pg_size_pretty(pg_database_size(current_database())) AS taille;

SELECT
    relname AS table_nom,
    pg_size_pretty(pg_total_relation_size(relid)) AS taille_totale
FROM pg_stat_user_tables
WHERE schemaname = 'ventes'
ORDER BY pg_total_relation_size(relid) DESC;

-- Étape 12 — Persistance
SELECT COUNT(*) AS nombre_clients
FROM ventes.clients;
