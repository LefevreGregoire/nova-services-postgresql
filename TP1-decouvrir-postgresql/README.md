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
| `clients` | `id` | `clients_email_unique` |
| `produits` | `id` | `produits_prix_positif`, `produits_stock_positif` |
| `commandes` | `id` | `commandes_client_fk` vers `clients`, `commandes_statut_valide` |
| `lignes_commande` | `commande_id`, `produit_id` | clés étrangères vers `commandes` et `produits`, `lignes_quantite_positive`, `lignes_prix_positif` |

J'ai ensuite importé les données avec `02_donnees.sql`, une seule fois.

| Table | Attendu après l'import | Observé sur la capture |
|---|---|---|
| clients | 5 | 6, avec Farid Moreau ajouté à l'étape 8 |
| produits | 5 | 5 |
| commandes | 4 | 5, avec la commande de Farid |
| lignes_commande | 6 | 6, puis 7 après le mini-exercice de l'étape 8 |

![Les quatre tables et leur nombre de lignes](captures/tp1_02_quatre_tables_comptages.jpg)

On garde `prix_unitaire` dans la ligne de commande parce que le prix du catalogue peut changer. La ligne garde le prix au moment de la vente, sinon une hausse de prix modifierait le montant des anciennes commandes et donc les factures. Ça permet aussi d'appliquer une remise sur une commande précise.

## Étape 7 : consulter les données

J'ai d'abord affiché la liste des clients.

![Liste des clients](captures/tp1_03_clients.jpg)

Les clientes de Bordeaux sont Alice Martin et Diana Petit.

![Clients de Bordeaux](captures/tp1_04_clients_bordeaux.jpg)

Les produits triés du plus cher au moins cher : écran 24 pouces (189,90), station USB-C (89,90), clavier (49,90), casque audio (39,90) et souris (24,90).

![Produits triés par prix](captures/tp1_05_produits_prix.jpg)

La jointure entre `commandes` et `clients` permet d'afficher chaque commande avec le nom de son client.

![Commandes avec le nom du client](captures/tp1_06_commandes_clients.jpg)

Pour le mini-exercice, j'ai cherché les produits dont le stock est inférieur à 35 :

```sql
SELECT nom, prix, stock
FROM ventes.produits
WHERE stock < 35
ORDER BY stock;
```

La requête renvoie l'écran 24 pouces (25) et la station USB-C (30).

![Produits avec un stock inférieur à 35](captures/tp1_07_mini_exercice_stock.jpg)

## Étape 8 : ajouter un client et une commande

J'ai ajouté le client Farid Moreau (id 6, Toulouse), puis une commande à son nom (commande 5, statut `en_attente`). Pour la commande, j'ai retrouvé le client par son email au lieu d'écrire son identifiant à la main.

![Commande de Farid](captures/tp1_09_commande_farid.jpg)

À ce moment, la commande 5 n'a aucune ligne. Elle n'apparaît donc pas dans le calcul des montants, car la jointure avec `lignes_commande` ignore les commandes sans ligne.

![Montants avant le mini-exercice](captures/tp1_08_montants_avant.jpg)

Pour le mini-exercice, il fallait ajouter deux claviers à cette commande. J'ai d'abord vérifié l'identifiant et le prix du clavier : id 1, 49,90.

![Identifiant et prix du clavier](captures/tp1_10_produit_clavier.jpg)

```sql
INSERT INTO ventes.lignes_commande
    (commande_id, produit_id, quantite, prix_unitaire)
VALUES (5, 1, 2, 49.90)
RETURNING commande_id, produit_id, quantite, prix_unitaire;
```

![Ajout des deux claviers](captures/tp1_11_insert_claviers_farid.jpg)

Le calcul des montants donne alors :

| Commande | Client | Montant |
|---|---|---|
| 1 | Alice Martin | 99,70 |
| 2 | Bob Bernard | 189,90 |
| 3 | Alice Martin | 114,80 |
| 4 | Charlie Robert | 79,80 |
| 5 | Farid Moreau | 99,80 |

![Montants après l'ajout des claviers](captures/tp1_12_montants_apres.jpg)

La commande 5 vaut bien 2 x 49,90 = 99,80.

## Étape 9 : tester l'intégrité des données

J'ai essayé d'insérer des données incorrectes, une requête à la fois. Toutes les tentatives sont refusées par PostgreSQL, et le nombre de lignes des tables ne change pas.

| Test | Contrainte | Ce qu'elle évite | Message d'erreur |
|---|---|---|---|
| Produit à -10 € | `produits_prix_positif` | un prix négatif qui fausserait les montants | `violates check constraint "produits_prix_positif"` |
| Réutiliser l'email d'Alice | `clients_email_unique` | deux clients avec le même email | `duplicate key value violates unique constraint "clients_email_unique"` |
| Commande pour le client 999 | `commandes_client_fk` | une commande liée à un client qui n'existe pas | `Key (client_id)=(999) is not present in table "clients"` |
| Commande au statut « perdue » | `commandes_statut_valide` | un statut que l'application ne connaît pas | `violates check constraint "commandes_statut_valide"` |
| Ligne avec une quantité de 0 | `lignes_quantite_positive` | une ligne qui ne correspond à aucune vente | `violates check constraint "lignes_quantite_positive"` |
| Supprimer Alice | `commandes_client_fk` | des commandes qui n'ont plus de client | `Key (id)=(1) is still referenced from table "commandes"` |

![Prix négatif refusé](captures/tp1_13_test_prix_negatif.jpg)

Pour le prix négatif, PostgreSQL vérifie la condition `prix >= 0` avant d'écrire la ligne. Comme elle est fausse, l'insertion est refusée. L'identifiant a quand même été pris dans la séquence, ce qui laisse un trou dans la numérotation sans conséquence.

![Email en double refusé](captures/tp1_14_test_email_doublon.jpg)

![Client inexistant refusé](captures/tp1_15_test_client_inexistant.jpg)

![Statut invalide refusé](captures/tp1_16_test_statut_invalide.jpg)

![Quantité nulle refusée](captures/tp1_17_test_quantite_nulle.jpg)

Le cas de la suppression d'Alice est intéressant. La clé étrangère protège aussi la table `clients` : Alice a les commandes 1 et 3, et comme aucune action `ON DELETE` n'est définie, PostgreSQL refuse de la supprimer. Pour pouvoir le faire, il faudrait d'abord traiter ses commandes, ou définir `ON DELETE CASCADE` ou `SET NULL` selon la règle métier.

![Suppression d'un client ayant des commandes](captures/tp1_25_test_suppression_client.jpg)

Ces règles sont appliquées par le serveur, donc elles fonctionnent quel que soit l'outil utilisé pour écrire dans la base. Elles protègent l'intégrité des données, l'un des trois objectifs vus en cours avec la confidentialité et la disponibilité. La confidentialité sera traitée au TP2 avec les rôles, et la disponibilité aux TP3 et TP5.

## Étape 10 : annuler une modification

Toutes les commandes de cette étape ont été lancées dans le même onglet, donc dans la même session. Le stock du clavier était de 40 au départ.

![Stock avant la transaction](captures/tp1_18_stock_avant_transaction.jpg)

Dans une transaction, j'ai retiré 2 claviers et le stock est passé à 38. Pendant la transaction, pgAdmin affiche une petite horloge sur la connexion.

![Modification dans la transaction](captures/tp1_19_transaction_update.jpg)

Après `ROLLBACK`, le stock est revenu à 40. Avec `COMMIT`, il serait resté à 38.

![Stock après le ROLLBACK](captures/tp1_20_rollback.jpg)

| Moment | Commande | Stock du clavier |
|---|---|---|
| Avant | `SELECT` | 40 |
| Dans la transaction | `BEGIN`, `UPDATE ... stock - 2`, puis `SELECT` | 38 |
| Annulation | `ROLLBACK` | - |
| Après | `SELECT` | 40 |

## Étape 11 : premiers contrôles d'administration

La vue `information_schema.tables` liste bien les 4 tables du schéma `ventes`.

![Tables du schéma ventes](captures/tp1_21_information_schema.jpg)

La base fait 63 MB. Ce chiffre comprend les 200 000 lignes de test ajoutées au TP4, et une base vide fait déjà environ 7,6 MB à cause du catalogue système.

![Taille de la base](captures/tp1_22_taille_base.jpg)

| Table | Données | Index | Taille totale |
|---|---|---|---|
| clients | 8 kB | 32 kB | 40 kB |
| commandes | 8 kB | 16 kB | 24 kB |
| lignes_commande | 8 kB | 16 kB | 24 kB |
| produits | 8 kB | 16 kB | 24 kB |

![Taille de chaque table](captures/tp1_23_taille_tables.jpg)

Chaque table occupe au moins 8 kB alors qu'elle contient très peu de données, car PostgreSQL stocke les données par pages de 8 kB. Chaque index a aussi ses propres pages : `clients` en a deux, la clé primaire et l'email unique, d'où ses 32 kB d'index. Chaque ligne a en plus un en-tête utilisé pour les transactions.

## Étape 12 : vérifier la persistance des données

Avant l'opération, il y avait 6 clients.

![Données avant la recréation des conteneurs](captures/tp1_24_persistance_avant.jpg)

J'ai lancé `docker compose down`, qui supprime les conteneurs et le réseau mais garde les volumes, puis `docker compose up -d` (`preuves/12_persistance_down_up_pgadmin.txt`).

Après la recréation, la date de démarrage du serveur (`pg_postmaster_start_time()`) a changé, ce qui prouve que c'est un nouveau processus PostgreSQL. On retrouve pourtant toujours les 6 clients, ainsi que les produits, commandes et lignes.

![Données après la recréation des conteneurs](captures/tp1_26_persistance_apres.jpg)

## Vérification complémentaire avec le terminal

Je me suis aussi connecté avec `psql` dans le conteneur (`preuves/11_psql_et_reseau.txt`) :

```bash
docker compose exec postgres psql -h 127.0.0.1 -U nova_admin -d nova_services -W
```

La requête de comptage renvoie bien 6 clients et `\dt ventes.*` liste les 4 tables. Les commandes `\dt` et `\q` ne fonctionnent pas dans pgAdmin : ce sont des commandes propres au client `psql`, elles ne sont pas envoyées au serveur.

## Questions de compréhension

1. Différence entre PostgreSQL et pgAdmin : PostgreSQL est le serveur qui stocke les données, exécute les requêtes et applique les contraintes. pgAdmin est un client web qui envoie les requêtes au serveur et affiche les résultats.
2. Différence entre base, schéma et table : la base est l'ensemble auquel on se connecte. Le schéma regroupe des objets dans la base. La table contient les lignes de données.
3. Pourquoi l'adresse `postgres` dans pgAdmin : pgAdmin est dans un autre conteneur, donc `localhost` désignerait son propre conteneur. Le nom `postgres` est résolu par Docker sur le réseau du projet.
4. Rôle d'une clé primaire : elle identifie chaque ligne de façon unique. Les clés étrangères s'appuient dessus.
5. Problème évité par une clé étrangère : les références vers des lignes qui n'existent pas, comme une commande pour un client inconnu, ou la suppression d'un client qui a encore des commandes.
6. Pourquoi `NOT NULL` et `CHECK` sur le prix : `NOT NULL` oblige à renseigner un prix et `CHECK` vérifie qu'il est positif. Un `CHECK` seul laisse passer une valeur vide.
7. Pourquoi garder le prix dans la ligne de commande : pour que le montant d'une commande ne change pas quand le prix du catalogue évolue.
8. Différence entre `COMMIT` et `ROLLBACK` : `COMMIT` valide les modifications de la transaction, `ROLLBACK` les annule toutes.
9. Pourquoi les données survivent à la recréation des conteneurs : elles sont dans le volume `postgres_data`, qui n'est pas supprimé par `docker compose down` sans l'option `-v`.
10. Pourquoi un volume ne remplace pas une sauvegarde : le volume est sur le même disque que le serveur. Une panne, un `down -v` ou une suppression par erreur le touche directement. Une sauvegarde est une copie séparée qu'on peut restaurer.

## Difficultés rencontrées

La commande de Farid n'apparaissait pas dans le calcul des montants juste après sa création. C'était normal : elle n'avait pas encore de ligne de commande, et la jointure l'écartait.

Après le `docker compose down`, il a fallu se reconnecter à pgAdmin. Le serveur enregistré était toujours là, car pgAdmin garde sa configuration dans son propre volume.

## État en fin de TP

Le schéma `ventes` contient 6 clients, 5 produits, 5 commandes et 7 lignes de commande. Le stock du clavier est de 40 et aucune transaction n'est restée ouverte.
