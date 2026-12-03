# TP1 : Découvrir PostgreSQL et administrer une première base de données

## Objectif

Le but de ce TP est de mettre en place PostgreSQL et pgAdmin avec Docker Compose, puis de créer la base `nova_services` de l'entreprise Nova Services : un schéma `ventes` avec quatre tables, des données fictives et quelques requêtes. J'ai aussi testé les contraintes d'intégrité, les transactions et la persistance des données.

Fichiers du TP :
- `../compose.yaml` : les deux services, à la racine du dépôt ;
- `sql/01_structure.sql` : création du schéma et des tables ;
- `sql/02_donnees.sql` : données de départ ;
- `sql/03_requetes.sql` : toutes les requêtes du TP ;
- `captures/` : captures de pgAdmin ;
- `preuves/` : sorties des commandes Docker.

Toutes les requêtes SQL ont été faites dans le Query Tool de pgAdmin. Le terminal m'a servi uniquement pour Docker.

## Étapes 1 et 2 : préparer le projet et démarrer les services

Les identifiants sont dans un fichier `.env`, exclu du dépôt par le `.gitignore`. Le fichier `compose.yaml` définit deux services :
- `postgres` avec l'image `postgres:17`, dont le port n'est pas publié sur l'ordinateur ;
- `pgadmin`, accessible uniquement en local sur `127.0.0.1:8085`.

Les données sont stockées dans des volumes nommés.

Après `docker compose up -d`, les deux conteneurs sont démarrés et PostgreSQL passe à l'état `healthy` (`preuves/01_environnement.txt`).

Un conteneur démarré n'est pas forcément prêt à recevoir des connexions. PostgreSQL a besoin de quelques secondes pour démarrer réellement. C'est pour cela que le `healthcheck` utilise `pg_isready`, et que pgAdmin attend que PostgreSQL soit `healthy` avant de démarrer.

## Étapes 3 et 4 : connexion avec pgAdmin et création de la base

Dans pgAdmin, j'ai enregistré le serveur « Nova Services » avec l'hôte `postgres`, le port 5432 et le compte `nova_admin`. L'hôte est `postgres` et pas `localhost`, car pgAdmin tourne dans son propre conteneur. Docker résout le nom du service vers l'adresse du conteneur PostgreSQL.

La base `nova_services` existe bien et la version est PostgreSQL 17.12.

![Base et version](captures/tp1_01_base_version.jpg)

## Étapes 5 et 6 : schéma, tables et données

Le script `01_structure.sql` crée le schéma `ventes` et les tables suivantes.

| Table | Clé primaire | Autres contraintes |
|---|---|---|
| `clients` | `id` | email unique |
| `produits` | `id` | prix et stock positifs |
| `commandes` | `id` | clé étrangère vers `clients`, liste de statuts autorisés |
| `lignes_commande` | `commande_id`, `produit_id` | clés étrangères vers `commandes` et `produits`, quantité et prix positifs |

J'ai ensuite importé les données avec `02_donnees.sql` : 5 clients, 5 produits, 4 commandes et 6 lignes de commande.

![Les quatre tables et leur nombre de lignes](captures/tp1_02_quatre_tables_comptages.jpg)

On garde `prix_unitaire` dans la ligne de commande parce que le prix du catalogue peut changer. La ligne garde le prix au moment de la vente, sinon une hausse de prix modifierait le montant des anciennes commandes.

## Étape 7 : consulter les données

J'ai fait les requêtes demandées : liste des clients, clients de Bordeaux, produits triés par prix, commandes avec le nom du client et montant de chaque commande. Par exemple, les clientes de Bordeaux sont Alice Martin et Diana Petit.

![Clients de Bordeaux](captures/tp1_04_clients_bordeaux.jpg)

Pour le mini-exercice, la requête `WHERE stock < 35` renvoie l'écran 24 pouces (25) et la station USB-C (30). Les autres requêtes de cette étape sont dans les captures `tp1_03` à `tp1_07`.

## Étape 8 : ajouter un client et une commande

J'ai ajouté le client Farid Moreau (id 6), puis une commande à son nom (commande 5). Pour la commande, j'ai retrouvé le client par son email au lieu d'écrire son identifiant à la main.

Pour le mini-exercice, j'ai ajouté deux claviers à cette commande, au prix de 49,90 chacun. Le calcul des montants donne alors :

| Commande | Client | Montant |
|---|---|---|
| 1 | Alice Martin | 99,70 |
| 2 | Bob Bernard | 189,90 |
| 3 | Alice Martin | 114,80 |
| 4 | Charlie Robert | 79,80 |
| 5 | Farid Moreau | 99,80 |

![Montants après l'ajout des claviers](captures/tp1_12_montants_apres.jpg)

Avant l'ajout des claviers, la commande 5 n'apparaissait pas dans ce calcul. La jointure avec `lignes_commande` ignore les commandes qui n'ont aucune ligne.

## Étape 9 : tester l'intégrité des données

J'ai essayé d'insérer des données incorrectes. Toutes les tentatives sont refusées par PostgreSQL.

| Test | Contrainte | Ce qu'elle évite |
|---|---|---|
| Produit à -10 € | `produits_prix_positif` | un prix négatif qui fausserait les montants |
| Réutiliser l'email d'Alice | `clients_email_unique` | deux clients avec le même email |
| Commande pour le client 999 | `commandes_client_fk` | une commande liée à un client qui n'existe pas |
| Commande au statut « perdue » | `commandes_statut_valide` | un statut que l'application ne connaît pas |
| Ligne avec une quantité de 0 | `lignes_quantite_positive` | une ligne qui ne correspond à aucune vente |
| Supprimer Alice | `commandes_client_fk` | des commandes qui n'ont plus de client |

![Prix négatif refusé](captures/tp1_13_test_prix_negatif.jpg)

Le cas de la suppression d'Alice est intéressant. La clé étrangère protège aussi la table `clients` : comme Alice a encore des commandes, PostgreSQL refuse de la supprimer.

![Suppression d'un client ayant des commandes](captures/tp1_25_test_suppression_client.jpg)

Ces règles sont appliquées par le serveur, donc elles fonctionnent quel que soit l'outil utilisé pour écrire dans la base.

## Étape 10 : annuler une modification

Le stock du clavier était de 40. Dans une transaction, j'ai retiré 2 claviers et le stock est passé à 38. Pendant la transaction, pgAdmin affiche une petite horloge sur la connexion.

![Modification dans la transaction](captures/tp1_19_transaction_update.jpg)

Après `ROLLBACK`, le stock est revenu à 40. Avec `COMMIT`, il serait resté à 38.

![Stock après le ROLLBACK](captures/tp1_20_rollback.jpg)

## Étape 11 : premiers contrôles d'administration

La vue `information_schema.tables` liste bien les 4 tables du schéma `ventes` (capture `tp1_21`). La base fait 63 MB. Ce chiffre comprend les 200 000 lignes de test ajoutées au TP4, et une base vide fait déjà environ 7,6 MB.

![Taille de chaque table](captures/tp1_23_taille_tables.jpg)

Chaque table occupe au moins 8 kB alors qu'elle contient très peu de données. PostgreSQL stocke les données par pages de 8 kB. Chaque index a aussi ses propres pages : `clients` en a deux, la clé primaire et l'email unique. Chaque ligne a en plus un en-tête utilisé pour les transactions.

## Étape 12 : vérifier la persistance des données

Avant l'opération, il y avait 6 clients. J'ai lancé `docker compose down`, qui supprime les conteneurs mais garde les volumes, puis `docker compose up -d` (`preuves/12_persistance_down_up_pgadmin.txt`).

Après la recréation, la date de démarrage du serveur a changé, ce qui prouve que c'est un nouveau processus PostgreSQL. On retrouve pourtant toujours les 6 clients.

![Données après la recréation des conteneurs](captures/tp1_26_persistance_apres.jpg)

Pour la vérification complémentaire demandée dans le sujet, je me suis aussi connecté avec `psql` dans le conteneur (`preuves/11_psql_et_reseau.txt`). La commande `\dt` ne fonctionne pas dans pgAdmin, car c'est une commande propre à `psql`.

## Questions de compréhension

1. Différence entre PostgreSQL et pgAdmin : PostgreSQL est le serveur qui stocke les données et exécute les requêtes. pgAdmin est un client web qui envoie les requêtes au serveur et affiche les résultats.
2. Différence entre base, schéma et table : la base est l'ensemble auquel on se connecte. Le schéma regroupe des objets dans la base. La table contient les lignes de données.
3. Pourquoi l'adresse `postgres` dans pgAdmin : pgAdmin est dans un autre conteneur, donc `localhost` désignerait son propre conteneur. Le nom `postgres` est résolu par Docker sur le réseau du projet.
4. Rôle d'une clé primaire : elle identifie chaque ligne de façon unique. Les clés étrangères s'appuient dessus.
5. Problème évité par une clé étrangère : les références vers des lignes qui n'existent pas, comme une commande pour un client inconnu.
6. Pourquoi `NOT NULL` et `CHECK` sur le prix : `NOT NULL` oblige à renseigner un prix et `CHECK` vérifie qu'il est positif. Un `CHECK` seul laisse passer une valeur vide.
7. Pourquoi garder le prix dans la ligne de commande : pour que le montant d'une commande ne change pas quand le prix du catalogue évolue.
8. Différence entre `COMMIT` et `ROLLBACK` : `COMMIT` valide les modifications de la transaction, `ROLLBACK` les annule toutes.
9. Pourquoi les données survivent à la recréation des conteneurs : elles sont dans le volume `postgres_data`, qui n'est pas supprimé par `docker compose down`.
10. Pourquoi un volume ne remplace pas une sauvegarde : le volume est sur le même disque que le serveur. Une panne, un `down -v` ou une suppression par erreur le touche directement. Une sauvegarde est une copie séparée qu'on peut restaurer.

## Difficultés rencontrées

La commande de Farid n'apparaissait pas dans le calcul des montants juste après sa création. C'était normal : elle n'avait pas encore de ligne de commande, et la jointure l'écartait.

Après le `docker compose down`, il a fallu se reconnecter à pgAdmin. Le serveur enregistré était toujours là, car pgAdmin garde sa configuration dans son propre volume.

## État en fin de TP

Le schéma `ventes` contient 6 clients, 5 produits, 5 commandes et 7 lignes de commande. Le stock du clavier est de 40 et aucune transaction n'est restée ouverte. Les autres captures sont dans le dossier `captures/`.
