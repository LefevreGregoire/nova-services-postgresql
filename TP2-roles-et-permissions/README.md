# TP2 : Sécuriser les accès à PostgreSQL avec les rôles et les permissions

## Objectif

Le but de ce TP est d'appliquer le principe du moindre privilège : chaque utilisateur de la base `nova_services` ne reçoit que les droits dont il a besoin. Chaque personne et chaque application a son propre compte, ce qui évite les comptes partagés et permet de savoir qui a fait quoi. Il y a deux profils : une analyste, Alice, qui doit seulement consulter les données, et l'application commerciale, qui doit pouvoir enregistrer des commandes sans toucher au catalogue.

Le script des rôles et des permissions est dans `sql/04_roles_permissions.sql`. Il ne contient aucun mot de passe. Je les ai définis à part et ils sont uniquement dans le fichier `.env`, qui n'est pas versionné.

Toutes les requêtes ont été faites dans le Query Tool de pgAdmin. Les captures sont dans le dossier `captures/`.

## Étapes 1 à 3 : création des groupes et des comptes

J'ai créé deux groupes sans droit de connexion (`NOLOGIN`) qui portent les permissions, puis un compte par utilisateur que j'ai rattaché à son groupe.

| Rôle | Type | Connexion | Groupe |
|---|---|---|---|
| `nova_lecture` | groupe | non | - |
| `nova_application` | groupe | non | - |
| `alice_analyste` | compte d'Alice | oui | `nova_lecture` |
| `nova_app` | compte de l'application | oui | `nova_application` |

L'intérêt est de définir les droits une seule fois sur le groupe. Pour ajouter un deuxième analyste, il suffira de le rattacher à `nova_lecture`.

![Appartenance des comptes aux groupes](captures/tp2_05_appartenances.jpg)

## Étapes 4 et 5 : accès à la base et permissions métier

J'ai d'abord retiré les droits donnés par défaut à `PUBLIC` sur la base, sur le schéma `ventes` et sur les tables. Ensuite j'ai accordé aux deux groupes `CONNECT` sur la base et `USAGE` sur le schéma, puis `SELECT` sur les quatre tables.

Pour l'application, j'ai ajouté :
- `INSERT` sur `clients`, `commandes` et `lignes_commande` ;
- `UPDATE` seulement sur la colonne `stock` de `produits` et sur la colonne `statut` de `commandes`.

Le droit de modification est donné colonne par colonne, ce qui empêche l'application de changer un prix ou le client d'une commande.

## Étape 6 : connexions de test

J'ai créé deux connexions supplémentaires dans pgAdmin : « Nova - Alice » avec le compte `alice_analyste` et « Nova - Application » avec `nova_app`. Tester depuis le compte administrateur ne prouverait rien, puisqu'il a tous les droits. La capture montre que la session est bien ouverte avec `nova_app`.

![Identité de la session de l'application](captures/tp2_06_application_identite.jpg)

## Étape 7 : tests avec le compte d'Alice

Alice peut lire les tables : la requête renvoie les 6 clients.

![Lecture autorisée pour Alice](captures/tp2_01_alice_lecture_autorisee.jpg)

Toutes ses tentatives d'écriture sont refusées. Par exemple, l'insertion d'un client renvoie `permission denied for table clients`.

![Insertion refusée pour Alice](captures/tp2_02_alice_insertion_refusee.jpg)

La modification et la suppression sont refusées de la même façon.

![Modification refusée pour Alice](captures/tp2_03_alice_modification_refusee.jpg)

![Suppression refusée pour Alice](captures/tp2_04_alice_suppression_refusee.jpg)

Alice ne peut pas non plus créer de table dans le schéma `ventes`.

![Création de table refusée pour Alice](captures/tp2_26_alice_creation_table_refusee.jpg)

## Étape 8 : tests avec le compte de l'application

J'ai fait les tests de l'application dans une transaction que j'ai annulée à la fin avec `ROLLBACK`, pour ne pas modifier les données. Dans cette transaction, l'application a pu ajouter un client, puis une commande et une ligne de commande.

![Insertion d'un client par l'application](captures/tp2_07_application_insertion_client.jpg)

![Insertion d'une commande et d'une ligne](captures/tp2_08_application_commande_ligne.jpg)

Elle a aussi pu passer le stock du clavier de 40 à 41.

![Modification du stock autorisée](captures/tp2_09_application_stock_autorise.jpg)

Après le `ROLLBACK`, le stock est revenu à 40 et le client de test n'existe plus.

![Vérification après le ROLLBACK](captures/tp2_10_application_rollback_verification.jpg)

La modification du statut d'une commande est aussi autorisée. La requête renvoie `UPDATE 0` car la commande ciblée n'existait plus après le `ROLLBACK`, mais il n'y a pas d'erreur de permission.

![Modification du statut autorisée](captures/tp2_11_application_statut_autorise.jpg)

En revanche, la modification du prix est refusée, car l'application n'a pas le droit `UPDATE` sur cette colonne.

![Modification du prix refusée](captures/tp2_12_application_prix_refuse.jpg)

La suppression d'une commande est aussi refusée.

![Suppression refusée pour l'application](captures/tp2_15_application_suppression_refusee.jpg)

J'ai fait deux tests en plus : changer le client d'une commande et ajouter un produit au catalogue. Les deux sont refusés, ce qui est le comportement voulu.

![Changement de client refusé](captures/tp2_13_application_client_commande_refuse.jpg)

![Ajout de produit refusé](captures/tp2_14_application_ajout_produit_refuse.jpg)

## Étape 9 : protection de la structure

Avec le compte administrateur, j'ai créé une table de test `ventes.tp2_test_suppression`.

![Table de test créée par l'administrateur](captures/tp2_16_structure_creation_admin.jpg)

L'application n'a pas pu la supprimer (`must be owner of table`).

![Suppression de la table refusée](captures/tp2_17_structure_suppression_refusee.jpg)

Elle ne peut pas non plus créer de nouvelle table dans le schéma `ventes` (`permission denied for schema ventes`).

![Création de table refusée](captures/tp2_18_structure_creation_refusee.jpg)

J'ai ensuite supprimé la table de test.

## Étape 10 : retirer puis rétablir une permission

J'ai retiré à l'application le droit de modifier le stock avec `REVOKE UPDATE (stock)`.

![Suppression de la table de test et REVOKE](captures/tp2_19_nettoyage_et_revoke.jpg)

Le même test qu'à l'étape 8 est alors refusé.

![Test après le REVOKE](captures/tp2_20_test_apres_revoke.jpg)

J'ai ensuite redonné le droit avec `GRANT UPDATE (stock)`.

![GRANT du droit sur le stock](captures/tp2_21_grant.jpg)

La modification fonctionne de nouveau.

![Test après le GRANT](captures/tp2_22_test_apres_grant.jpg)

## Matrice des permissions

| Opération | Alice, attendu | Alice, observé | Application, attendu | Application, observé |
|---|---|---|---|---|
| Lire les quatre tables | autorisé | autorisé | autorisé | autorisé |
| Ajouter un client | refusé | refusé | autorisé | autorisé |
| Ajouter une commande et ses lignes | refusé | refusé | autorisé | autorisé |
| Modifier le stock | refusé | refusé | autorisé | autorisé |
| Modifier le statut d'une commande | refusé | refusé | autorisé | autorisé |
| Modifier le prix d'un produit | refusé | refusé | refusé | refusé |
| Supprimer des lignes | refusé | refusé | refusé | refusé |
| Créer une table dans `ventes` | refusé | refusé | refusé | refusé |
| Supprimer une table de l'administrateur | refusé | refusé | refusé | refusé |

Tous les résultats observés correspondent à ce qui était attendu.

## Étape 11 : permissions effectives

J'ai vérifié les droits avec les fonctions `has_database_privilege`, `has_table_privilege` et `has_column_privilege`. Le résultat est cohérent avec la matrice : Alice peut lire mais pas insérer, et l'application peut modifier le stock mais pas le prix.

![Permissions effectives](captures/tp2_23_permissions_effectives.jpg)

Comme `\dp` n'existe pas dans pgAdmin, j'ai affiché les droits des tables et des colonnes avec une requête sur `pg_class` et `pg_attribute`.

![Droits sur les tables et les colonnes](captures/tp2_24_privileges_tables_colonnes.jpg)

## Étape 12 : désactiver le compte d'Alice

Avant de commencer, Alice avait une session ouverte dans pgAdmin.

![Session d'Alice ouverte](captures/tp2_25_alice_session_ouverte.jpg)

J'ai lancé `ALTER ROLE alice_analyste NOLOGIN`. Le compte ne peut plus se connecter, mais ses sessions déjà ouvertes dans pgAdmin sont toujours actives.

![Sessions d'Alice toujours ouvertes après NOLOGIN](captures/tp2_27_alice_nologin_sessions_restantes.jpg)

Une nouvelle connexion avec le compte d'Alice est refusée.

![Connexion refusée](captures/tp2_28_alice_connexion_refusee.jpg)

Pour couper les sessions restantes, j'ai utilisé `pg_terminate_backend`.

![Fermeture des sessions d'Alice](captures/tp2_29_terminate_sessions_alice.jpg)

J'ai ensuite réactivé le compte avec `ALTER ROLE alice_analyste LOGIN`.

![Compte d'Alice réactivé](captures/tp2_30_alice_reactivee.jpg)

Dans l'onglet d'Alice, pgAdmin a indiqué que la connexion était perdue, ce qui est l'effet du `pg_terminate_backend`.

![Connexion perdue dans l'onglet d'Alice](captures/tp2_31_alice_connexion_perdue.jpg)

Après reconnexion, Alice peut de nouveau lire les données.

![Alice reconnectée](captures/tp2_32_alice_reconnectee.jpg)

## Bonus : droits des futures tables

Avec `ALTER DEFAULT PRIVILEGES`, j'ai donné au groupe `nova_lecture` le droit de lecture sur les tables que `nova_admin` créera plus tard dans `ventes`. J'ai créé une table `tp2_evenements` pour tester.

![Règle par défaut et table de test](captures/tp2_33_bonus_default_privileges.jpg)

Alice a pu la lire sans `GRANT` supplémentaire.

![Lecture d'Alice sur la nouvelle table](captures/tp2_34_bonus_lecture_alice.jpg)

J'ai ensuite supprimé la table et retiré la règle.

![Nettoyage du bonus](captures/tp2_35_bonus_nettoyage.jpg)

## Questions de compréhension

Pourquoi ne pas utiliser `GRANT ALL` ?

`GRANT ALL` donnerait aussi les droits de suppression et de modification sur toutes les colonnes. Une erreur de l'application pourrait alors effacer ou modifier des données qu'elle ne devrait pas toucher. Il vaut mieux donner seulement ce qui est nécessaire.

Pourquoi l'application peut modifier `stock` mais pas `prix` ?

Le droit `UPDATE` a été donné uniquement sur la colonne `stock`. PostgreSQL vérifie chaque colonne utilisée dans le `SET`, donc la modification du prix est refusée.

1. Différence entre authentification et autorisation : l'authentification vérifie qui se connecte, avec le compte et le mot de passe. L'autorisation définit ce que ce compte a le droit de faire une fois connecté.
2. Différence entre `LOGIN` et `NOLOGIN` : un rôle `LOGIN` peut ouvrir une session, c'est un compte. Un rôle `NOLOGIN` ne peut pas se connecter et sert de groupe.
3. Intérêt des groupes : les droits sont définis une seule fois. Ajouter ou retirer un utilisateur se fait en une commande, et tous les membres ont les mêmes droits.
4. Pourquoi `CONNECT` ne suffit pas : il faut aussi `USAGE` sur le schéma et des droits sur chaque table. Sans eux, la connexion marche mais les requêtes sont refusées.
5. Différence entre `USAGE` et `CREATE` sur un schéma : `USAGE` permet d'utiliser les objets du schéma, `CREATE` permet d'en créer de nouveaux.
6. Pourquoi limiter `UPDATE` à certaines colonnes : pour que l'application ne puisse modifier que ce qui concerne son travail, même en cas de bug.
7. Pourquoi tester avec de vraies connexions : l'administrateur a tous les droits, donc un test fait avec son compte réussit toujours et ne prouve rien.
8. Pourquoi un `REVOKE` ne suffit pas toujours : un rôle peut avoir le même droit d'une autre façon, par exemple par un autre groupe ou par `PUBLIC`. Il faut vérifier le résultat avec `has_table_privilege`.
9. `NOLOGIN` ferme-t-il les connexions ouvertes ? Non, il bloque seulement les nouvelles connexions. Je l'ai constaté à l'étape 12 et j'ai dû utiliser `pg_terminate_backend`.
10. À quoi sert `ALTER DEFAULT PRIVILEGES` ? À définir à l'avance les droits des tables qui seront créées plus tard. Les tables existantes ne sont pas concernées.

## Difficultés rencontrées

Après le `pg_terminate_backend`, l'onglet d'Alice dans pgAdmin a affiché un message de connexion perdue. C'est l'effet de la commande, qui coupe la session côté serveur. Il a fallu se reconnecter.

Les numéros de client et de commande obtenus pendant les tests étaient plus grands que prévu. Une séquence continue d'avancer même quand la transaction est annulée, donc les essais précédents avaient déjà utilisé des numéros.

## État en fin de TP

Le compte d'Alice est réactivé et le droit de modifier le stock est rétabli pour l'application. Il ne reste aucune transaction ouverte ni aucune table de test. Les données sont intactes pour le TP3 : 6 clients, 5 produits, 5 commandes et 7 lignes de commande. La 7ᵉ ligne vient du TP1.

![État final](captures/tp2_36_etat_final.jpg)
