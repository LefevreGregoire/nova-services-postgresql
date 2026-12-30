# TP4 : Optimiser les requêtes et organiser le stockage PostgreSQL

## Objectif

Le but de ce TP est de mesurer l'effet des index sur des requêtes fréquentes, avec une table de 200 000 commandes. J'ai comparé les plans d'exécution avant et après chaque index, puis j'ai testé le déplacement d'une table et d'un index dans un tablespace.

Tout le SQL a été exécuté dans le Query Tool de pgAdmin, avec le compte `nova_admin` sur la base `nova_services`. Le terminal m'a servi uniquement pour Docker (`preuves/`).

J'ai suivi la démarche vue en cours : observer, formuler une hypothèse, modifier un seul élément, puis mesurer à nouveau. Pour chaque mesure, j'ai lancé la requête une première fois sans la compter, puis trois fois de suite dans les mêmes conditions. Je garde la médiane des trois temps d'exécution, et je compare aussi le type de parcours, le nombre de lignes lues et le nombre de blocs.

## Étapes 1 à 3 : préparation des données

J'ai créé le schéma `atelier_perf` et la table `atelier_perf.commandes`, avec une clé primaire et deux contraintes : montant positif et statut autorisé. Les données ont été générées avec `generate_series`, en une seule fois.

| Nombre de commandes | Nombre de clients | Commandes du client 42 |
|---|---|---|
| 200 000 | 1 000 | 200 |

## Étape 4 : statistiques et stockage initial

Après un `ANALYZE`, la table occupe 43 MB et les index 4 408 kB, soit 48 MB au total.

![Taille initiale](captures/tp4_01_taille_initiale.jpg)

Il y a déjà de l'espace occupé par les index alors que je n'en ai créé aucun. La clé primaire crée automatiquement un index B-tree unique sur `id`. La taille de la table et celle des index donnent bien le total, aux arrondis près, car `pg_total_relation_size` est la somme de `pg_table_size` et de `pg_indexes_size`.

## Étape 5 : EXPLAIN et EXPLAIN ANALYZE

`EXPLAIN` affiche le plan prévu sans exécuter la requête. `EXPLAIN (ANALYZE, BUFFERS)` exécute vraiment la requête et ajoute le temps réel, le nombre de lignes réel et les blocs lus.

## Étapes 6 à 8 : commandes d'un client, avant et après l'index

La requête testée récupère les commandes du client 42 :

```sql
SELECT id, client_id, date_commande, montant
FROM atelier_perf.commandes
WHERE client_id = 42;
```

J'ai refait cette série de mesures en repartant de l'état initial. J'ai donc supprimé les deux index créés lors de mes premiers essais, puis relancé `ANALYZE` pour que la mesure de départ se fasse bien sans index.

![Suppression des index avant la mesure de départ](captures/tp4_02a_suppression_index_etat_initial.jpg)

Sans index, PostgreSQL lit toute la table en parallèle et écarte presque toutes les lignes avec un filtre :

```
Gather  (actual time=0.365..13.359 rows=200 loops=1)
  Workers Launched: 2
  Buffers: shared hit=544 read=5012
  ->  Parallel Seq Scan on commandes  (actual time=0.088..8.125 rows=67 loops=3)
        Filter: (client_id = 42)
        Rows Removed by Filter: 66600
Execution Time: 13.439 ms
```

![Plan sans index](captures/tp4_02_plan_avant_index.jpg)

J'ai ensuite créé l'index `idx_perf_commandes_client` sur `client_id`, puis relancé `ANALYZE`.

```sql
CREATE INDEX idx_perf_commandes_client ON atelier_perf.commandes (client_id);
ANALYZE atelier_perf.commandes;
```

![Index simple créé](captures/tp4_03a_index_simple_cree.jpg)

Le plan utilise maintenant l'index :

```
Bitmap Heap Scan on commandes  (actual time=0.057..0.326 rows=200 loops=1)
  Recheck Cond: (client_id = 42)
  Buffers: shared hit=203
  ->  Bitmap Index Scan on idx_perf_commandes_client  (rows=200 loops=1)
        Index Cond: (client_id = 42)
Execution Time: 0.352 ms
```

![Plan avec l'index simple](captures/tp4_03_plan_apres_index_simple.jpg)

| Mesure | Sans index | Avec l'index |
|---|---|---|
| Préparation, non comptée | 13,718 ms | 1,977 ms |
| Exécution 1 | 13,287 ms | 0,301 ms |
| Exécution 2 | 14,669 ms | 0,286 ms |
| Exécution 3 | 13,439 ms | 0,352 ms |
| Médiane | 13,439 ms | 0,301 ms |

| Indicateur | Sans index | Avec l'index |
|---|---|---|
| Médiane du temps d'exécution | 13,439 ms | 0,301 ms |
| Type de parcours | Parallel Seq Scan | Bitmap Index Scan puis Bitmap Heap Scan |
| Lignes retournées | 200 | 200 |
| Lignes lues puis écartées | 199 800 | 0 |
| Blocs lus | 5 556 | 203 |

La requête est environ 45 fois plus rapide et lit 27 fois moins de blocs. Sans index, la plupart des blocs sont notés `read` même après plusieurs exécutions. Pour lire une grande table en entier, PostgreSQL n'utilise qu'une petite partie de son cache, donc les pages viennent du cache du système.

## Étape 9 : les cinq dernières commandes du client

La requête cherche les 5 commandes les plus récentes du client 42 depuis juillet :

```sql
SELECT id, client_id, date_commande, montant
FROM atelier_perf.commandes
WHERE client_id = 42 AND date_commande >= '2026-07-01'
ORDER BY date_commande DESC
LIMIT 5;
```

Avec l'index simple, PostgreSQL retrouve les 200 commandes du client, écarte les 99 d'avant juillet, puis trie les 101 restantes pour garder 5 lignes. Le `LIMIT 5` n'empêche donc pas de lire des centaines de lignes : il faut tout trier avant de savoir quelles sont les 5 plus récentes.

```
Limit  (actual time=0.391..0.393 rows=5)
  ->  Sort  Sort Key: date_commande DESC  Sort Method: top-N heapsort
        ->  Bitmap Heap Scan on commandes  (rows=101)
              Filter: (date_commande >= '2026-07-01 00:00:00')
              Rows Removed by Filter: 99
              ->  Bitmap Index Scan on idx_perf_commandes_client  (rows=200)
Execution Time: 0.427 ms
```

![Plan avec l'index simple](captures/tp4_04_dernieres_commandes_index_simple.jpg)

J'ai créé l'index composé `idx_perf_commandes_client_date` :

```sql
CREATE INDEX idx_perf_commandes_client_date
    ON atelier_perf.commandes (client_id, date_commande DESC);
ANALYZE atelier_perf.commandes;
```

Le plan devient un simple Index Scan, sans tri :

```
Limit  (actual time=0.031..0.039 rows=5 loops=1)
  Buffers: shared hit=8
  ->  Index Scan using idx_perf_commandes_client_date on commandes  (rows=5 loops=1)
        Index Cond: ((client_id = 42) AND (date_commande >= '2026-07-01 00:00:00'))
Execution Time: 0.056 ms
```

![Plan avec l'index composé](captures/tp4_05_dernieres_commandes_index_compose.jpg)

| Mesure | Index simple | Index composé |
|---|---|---|
| Préparation, non comptée | 0,299 ms | 0,088 ms |
| Exécution 1 | 0,342 ms | 0,058 ms |
| Exécution 2 | 0,328 ms | 0,097 ms |
| Exécution 3 | 0,427 ms | 0,056 ms |
| Médiane | 0,342 ms | 0,058 ms |
| Parcours | Bitmap Index Scan, Bitmap Heap Scan, Sort, Limit | Index Scan, Limit |
| Blocs lus | 203 | 8 |
| Lignes lues dans la table | 200 | 5 |

Mon hypothèse était qu'un index sur le client et la date permettrait d'éviter le tri et de s'arrêter après 5 lignes. Le nouveau plan le confirme : les lignes sont déjà rangées par client puis par date dans l'index. PostgreSQL les lit dans le bon ordre et s'arrête après 5. Le gain en temps est d'environ 6 fois, et surtout il y a 25 fois moins de blocs lus.

## Étape 10 : un index qui n'aide pas

J'ai mesuré `SELECT SUM(montant) FROM atelier_perf.commandes`. Le plan reste un parcours séquentiel parallèle des 5 556 blocs de la table. Les trois exécutions donnent 18,043, 19,478 et 19,214 ms, soit une médiane de 19,214 ms.

![Plan du SUM](captures/tp4_06_sum_seq_scan.jpg)

L'index sur `client_id` ne peut pas aider : la requête a besoin du montant de toutes les lignes, et aucun index ne contient cette colonne. Lire toute la table d'un coup est ici la meilleure solution.

## Étape 11 : coût des index

| Index | Taille |
|---|---|
| idx_perf_commandes_client_date | 6 184 kB |
| commandes_pkey | 4 408 kB |
| idx_perf_commandes_client | 1 352 kB |

| | Table | Index | Total |
|---|---|---|---|
| Avant les index | 43 MB | 4 408 kB | 48 MB |
| Après les deux index | 43 MB | 12 MB | 55 MB |

![Taille après les index](captures/tp4_07_taille_apres_index.jpg)

Les deux recherches sont beaucoup plus rapides, mais les index prennent environ 7 MB de plus. Chaque insertion doit aussi mettre à jour deux index supplémentaires.

L'index composé commence par `client_id`, donc il peut aussi servir pour une recherche sur `client_id` seul. L'index simple devient en partie inutile. Je l'ai gardé comme demandé dans le sujet, mais en production il faudrait vérifier s'il est encore utilisé avant de le supprimer.

## Étape 12 : maintenance

L'autovacuum est activé. J'ai lancé `VACUUM (ANALYZE)` sur la table, et il s'est terminé sans erreur. `ANALYZE` met à jour les statistiques du planificateur. `VACUUM` permet de réutiliser la place des anciennes versions de lignes, mais il ne réduit pas forcément la taille du fichier. Pour ça il faudrait `VACUUM FULL`, qui réécrit toute la table avec un verrou exclusif. Il doit donc être planifié pendant une période de maintenance.

## Étapes 13 et 14 : emplacement de stockage et tablespace

J'ai ajouté un volume Docker dans `compose.yaml`, monté dans le conteneur PostgreSQL :

```yaml
services:
  postgres:
    volumes:
      - postgres_data:/var/lib/postgresql/data
      - postgres_tablespace:/var/lib/postgresql/tablespaces/atelier
volumes:
  postgres_data:
  pgadmin_data:
  postgres_tablespace:
```

Après `docker compose up -d`, j'ai donné le dossier à l'utilisateur `postgres` avec `chown` et `chmod 700` (`preuves/01_volume_tablespace.txt`). J'ai ensuite créé le tablespace :

```sql
CREATE TABLESPACE tp4_stockage OWNER nova_admin LOCATION '/var/lib/postgresql/tablespaces/atelier';
```

## Étapes 15 et 16 : déplacement et vérification

J'ai déplacé l'index composé puis la table dans `tp4_stockage`.

```sql
ALTER INDEX atelier_perf.idx_perf_commandes_client_date SET TABLESPACE tp4_stockage;
ALTER TABLE atelier_perf.commandes SET TABLESPACE tp4_stockage;
```

La table et l'index composé sont bien dans le nouveau tablespace. Les deux autres index sont restés dans `pg_default` : déplacer une table ne déplace pas ses index.

![Emplacement des objets](captures/tp4_08_placement_tablespace.jpg)

Le dossier du tablespace fait 50 Mo (`preuves/02_taille_repertoire_tablespace.txt`). La table contient toujours 200 000 lignes, dont 200 pour le client 42, et la requête de l'étape 9 utilise toujours l'index composé avec 8 blocs.

![Plan après le déplacement](captures/tp4_09_plan_apres_deplacement.jpg)

Ce test montre qu'on peut choisir où placer une table ou un index. Il ne montre pas de gain de performance, car les deux volumes Docker sont sur le même disque.

## Mini-exercice : choix des supports

| Données | Support | Justification |
|---|---|---|
| Tables actives et index très utilisés | SSD local | accès rapides et nombreux |
| Journaux WAL | SSD local, si possible séparé | écrits à chaque `COMMIT`, ils ralentissent toutes les transactions s'ils sont lents |
| Historique peu consulté | disque de grande capacité avec un tablespace dédié | gros volume mais rarement lu |
| Sauvegardes | stockage séparé du serveur | ne doivent pas être perdues en même temps que la base (TP3) |

Avant de déplacer des données, il faudrait mesurer la taille et la croissance des tables, leur fréquence d'utilisation avec `pg_stat_user_tables`, et les performances réelles de chaque disque. Il faut aussi prévoir le verrou pendant le déplacement et ajouter le tablespace à la stratégie de sauvegarde.

## Étape 17 : retour au stockage initial

```sql
ALTER TABLE atelier_perf.commandes SET TABLESPACE pg_default;
ALTER INDEX atelier_perf.idx_perf_commandes_client_date SET TABLESPACE pg_default;
DROP TABLESPACE tp4_stockage;
```

Il ne reste que les tablespaces `pg_default` et `pg_global`, et tous les objets de `atelier_perf` sont revenus dans `pg_default`. Le dossier du volume est vide (`preuves/03_repertoire_tablespace_vide.txt`).

![Retour au stockage initial](captures/tp4_10_retour_stockage_initial.jpg)

## Questions de compréhension

1. Pourquoi générer beaucoup de données : avec quelques lignes, tout tient dans une page et un index ne sert à rien. Avec 200 000 lignes, les différences entre les plans deviennent mesurables.
2. Différence entre `EXPLAIN` et `EXPLAIN ANALYZE` : `EXPLAIN` montre le plan prévu sans exécuter la requête. `EXPLAIN ANALYZE` l'exécute et donne les valeurs réelles. Sur un `UPDATE` ou un `DELETE`, il modifie donc les données.
3. Pourquoi le coût n'est pas une durée : c'est une unité interne qui sert à comparer les plans entre eux. Le temps réel dépend de la machine, du cache et de la charge.
4. À quoi sert `ANALYZE` : à calculer des statistiques sur les valeurs des colonnes. Le planificateur s'en sert pour estimer le nombre de lignes et choisir le plan. Ici, il prévoyait 199 lignes pour le client 42, pour 200 réelles.
5. Pourquoi l'index de la clé primaire ne suffit pas : il est trié sur `id` et pas sur `client_id`. Il ne permet pas de trouver directement les commandes d'un client.
6. Intérêt de l'index `(client_id, date_commande)` : les commandes sont rangées par client puis par date. PostgreSQL trouve directement les plus récentes sans trier.
7. Pourquoi un parcours séquentiel n'est pas forcément un problème : quand la requête a besoin de presque toute la table, comme pour `SUM(montant)`, lire la table en entier est le plus efficace.
8. Coûts d'un index : la place sur le disque, la mise à jour à chaque insertion ou modification, et le verrou pendant sa création.
9. Pourquoi répéter les mesures : le temps varie selon le cache et la charge de la machine. Ici, la première exécution du `SUM` a pris 25 ms et les suivantes environ 19 ms. La médiane donne une valeur plus fiable.
10. Deux volumes Docker sont-ils deux disques ? Non. Par défaut, ce sont deux dossiers sur le même disque de l'hôte.
11. Déplacer une table déplace-t-il ses index ? Non. Je l'ai vu à l'étape 15 : la clé primaire et l'index simple sont restés dans `pg_default`.
12. Pourquoi prendre en compte les tablespaces dans les sauvegardes : leurs fichiers sont en dehors du dossier de données principal. Une sauvegarde qui ne copie que `postgres_data` serait incomplète.

## Recommandation pour Nova Services

La recherche des commandes d'un client était la requête la plus coûteuse : elle lisait toute la table pour garder 0,1 % des lignes. Je recommande de créer l'index composé `(client_id, date_commande DESC)`, qui sert à la fois à cette recherche et à l'affichage des dernières commandes. En production, il faudrait le créer avec `CREATE INDEX CONCURRENTLY` pour ne pas bloquer les écritures.

Il ne faut pas ajouter d'index sans raison. Je conseille de surveiller leur utilisation avec `pg_stat_user_indexes`, de laisser l'autovacuum activé, et de vérifier chaque changement avec `EXPLAIN (ANALYZE, BUFFERS)` sur plusieurs mesures. Les tablespaces ne sont utiles que si on a vraiment des disques différents.

## Difficultés rencontrées

Les temps d'exécution changeaient d'une exécution à l'autre, surtout la première fois. J'ai donc fait une exécution de préparation avant chaque série de mesures et j'ai gardé la médiane.

Juste après le déplacement dans le tablespace, la première exécution lisait les blocs depuis le disque (`shared read`), car les fichiers venaient d'être réécrits. Les exécutions suivantes étaient de nouveau en cache.

## État en fin de TP

La table `atelier_perf.commandes` contient 200 000 lignes et garde ses trois index, dans `pg_default`. Le tablespace `tp4_stockage` est supprimé et le volume `postgres_tablespace` est vide. Les tables du schéma `ventes` n'ont pas été modifiées.
