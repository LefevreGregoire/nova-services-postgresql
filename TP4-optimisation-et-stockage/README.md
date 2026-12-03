# TP4 — Optimiser les requêtes et organiser le stockage PostgreSQL

**Entreprise :** Nova Services — **Base :** `nova_services`, schéma `atelier_perf` — **Instance :** PostgreSQL 17.12 (Docker) — **Date :** 30/11/2026
**Outil utilisé :** pgAdmin 4. Tout le SQL a été exécuté dans le Query Tool `nova_services` / `nova_admin`.
**Preuves :**
- `captures/tp4_*.jpg` : captures pgAdmin (plans, tailles, tablespace).
- `preuves/` : sorties terminal, uniquement pour les commandes Docker (volume, `du`, `ls`).

> **Protocole de mesure (pgAdmin) :** pour chaque requête, une exécution de préparation (non comptée) puis trois exécutions mesurées avec le bouton *Execute*. On relève l'`Execution Time` affiché sur la dernière ligne du plan, puis on calcule la médiane. La capture montre le plan de la 3ᵉ exécution.
> Les mesures ont été **refaites le 03/12/2026** à partir de l'état initial : les deux index ont été supprimés, puis `ANALYZE` a été lancé (capture `tp4_02a_suppression_index_etat_initial.jpg`). Les temps diffèrent donc un peu de ceux du 30/11, mais les plans et les blocs sont identiques.

![tp4_02a_suppression_index_etat_initial](captures/tp4_02a_suppression_index_etat_initial.jpg)
*tp4_02a — suppression index etat initial*

---

## 1. Préparation (étapes 1 à 3)

- Environnement : base `nova_services`, compte `nova_admin`, **PostgreSQL 17.12**. Auto-commit est activé dans pgAdmin.
- `CREATE SCHEMA atelier_perf;` puis création de `atelier_perf.commandes` (clé primaire en identité, contraintes `perf_montant_positif` et `perf_statut_valide`).
- Génération par `generate_series(1, 200000)`, exécutée une seule fois. Résultat : `INSERT 0 200000`, en 1,03 s.

| Nombre de commandes | Nombre de clients | Commandes du client 42 |
|---|---|---|
| 200 000 | 1 000 | 200 |

## 2. Statistiques et stockage initial (étape 4)

`ANALYZE atelier_perf.commandes;` a été exécuté. Capture : `tp4_01_taille_initiale.jpg`.

![tp4_01_taille_initiale](captures/tp4_01_taille_initiale.jpg)
*tp4_01 — taille initiale*

| Table | Index | Total |
|---|---|---|
| 43 MB | 4 408 kB | 48 MB |

**Pourquoi existe-t-il déjà un espace occupé par les index ?**
La déclaration `PRIMARY KEY` crée automatiquement un index B-tree unique, `commandes_pkey` sur `id`, pour garantir l'unicité. Ses 4 408 kB sont ceux qui apparaissent.

## 3. EXPLAIN et EXPLAIN ANALYZE (étape 5)

- `EXPLAIN` affiche le plan **estimé** sans exécuter la requête : `Gather → Parallel Seq Scan on commandes (cost=0.00..6597.67 rows=83)`, `Filter: (client_id = 42)`.
- `EXPLAIN (ANALYZE, BUFFERS)` **exécute** la requête et ajoute les mesures réelles : `actual time`, lignes réelles, `Buffers`, `Planning Time`, `Execution Time`.

## 4. Recherche des commandes d'un client : avant et après l'index simple (étapes 6 à 8)

Requête : `SELECT id, client_id, date_commande, montant FROM atelier_perf.commandes WHERE client_id = 42;`

**Plan avant** (capture `tp4_02_plan_avant_index.jpg`) :
```
Gather  (cost=1000.00..7617.57 rows=199 width=26) (actual time=0.365..13.359 rows=200 loops=1)
  Workers Planned: 2 / Workers Launched: 2
  Buffers: shared hit=544 read=5012
  ->  Parallel Seq Scan on commandes  (cost=0.00..6597.67 rows=83 width=26) (actual time=0.088..8.125 rows=67 loops=3)
        Filter: (client_id = 42)
        Rows Removed by Filter: 66600
        Buffers: shared hit=544 read=5012
Execution Time: 13.439 ms
```

![tp4_02_plan_avant_index](captures/tp4_02_plan_avant_index.jpg)
*tp4_02 — plan avant index*

Index créé : `CREATE INDEX idx_perf_commandes_client ON atelier_perf.commandes (client_id);` (B-tree), suivi de `ANALYZE`. `pg_indexes` liste bien `commandes_pkey` et `idx_perf_commandes_client` (capture `tp4_03a_index_simple_cree.jpg`).

![tp4_03a_index_simple_cree](captures/tp4_03a_index_simple_cree.jpg)
*tp4_03a — index simple cree*

**Plan après** (capture `tp4_03_plan_apres_index_simple.jpg`) :
```
Bitmap Heap Scan on commandes  (cost=5.84..681.89 rows=199 width=26) (actual time=0.057..0.326 rows=200 loops=1)
  Recheck Cond: (client_id = 42)
  Heap Blocks: exact=200
  Buffers: shared hit=203
  ->  Bitmap Index Scan on idx_perf_commandes_client  (cost=0.00..5.79 rows=199 width=0) (actual ... rows=200 loops=1)
        Index Cond: (client_id = 42)
        Buffers: shared hit=3
Execution Time: 0.352 ms
```

![tp4_03_plan_apres_index_simple](captures/tp4_03_plan_apres_index_simple.jpg)
*tp4_03 — plan apres index simple*

| Mesure | Sans index sur client_id | Avec idx_perf_commandes_client |
|---|---|---|
| Préparation (non comptée) | 13,718 ms | 1,977 ms |
| Exécution 1 | 13,287 ms | 0,301 ms |
| Exécution 2 | 14,669 ms | 0,286 ms |
| Exécution 3 | 13,439 ms | 0,352 ms |
| **Médiane** | **13,439 ms** | **0,301 ms** |

| Indicateur | Avant | Après |
|---|---|---|
| Médiane du temps d'exécution | 13,439 ms | 0,301 ms |
| Type de parcours | Parallel Seq Scan (Gather, 2 workers) avec `Filter` | Bitmap Index Scan, puis Bitmap Heap Scan |
| Lignes retournées | 200 | 200 |
| Lignes lues puis écartées | 199 800 (66 600 × 3 processus) | 0 |
| Blocs consultés | 5 556 (toute la table : 544 `hit` + 5 012 `read`) | 203 (3 d'index et 200 de table, tous `hit`) |

**Facteur d'accélération = 13,439 / 0,301 ≈ 45.** Le nombre de blocs lus est divisé par environ 27.
Sans index, la plupart des blocs apparaissent en `read` même après plusieurs exécutions. Pour un parcours séquentiel d'une grande table, PostgreSQL utilise un petit anneau de tampons (*ring buffer*) au lieu de remplir tout son cache. Les pages viennent alors du cache du système, sans accès disque réel : la mesure reste « à chaud ». Avec l'index, les 203 blocs restent en `shared hit`.

## 5. Les cinq dernières commandes du client 42 depuis juillet (étape 9)

Requête : `… WHERE client_id = 42 AND date_commande >= '2026-07-01' ORDER BY date_commande DESC LIMIT 5;`

**Avec l'index simple** (capture `tp4_04_dernieres_commandes_index_simple.jpg`) :
```
Limit  (actual time=0.391..0.393 rows=5)              Buffers: shared hit=203
  ->  Sort  Sort Key: date_commande DESC  Sort Method: top-N heapsort  Memory: 25kB
        ->  Bitmap Heap Scan on commandes  (rows=101)
              Recheck Cond: (client_id = 42)
              Filter: (date_commande >= '2026-07-01 00:00:00')
              Rows Removed by Filter: 99
              ->  Bitmap Index Scan on idx_perf_commandes_client  (rows=200)
Execution Time: 0.427 ms
```

![tp4_04_dernieres_commandes_index_simple](captures/tp4_04_dernieres_commandes_index_simple.jpg)
*tp4_04 — dernieres commandes index simple*

L'index simple retrouve les 200 commandes du client. Il faut ensuite lire les 200 pages, écarter 99 lignes avec le filtre sur la date, puis **trier** les 101 lignes restantes pour en garder 5 (nœud `Sort`).

Index composé créé : `CREATE INDEX idx_perf_commandes_client_date ON atelier_perf.commandes (client_id, date_commande DESC);`, suivi de `ANALYZE`.

**Avec l'index composé** (capture `tp4_05_dernieres_commandes_index_compose.jpg`) :
```
Limit  (cost=0.42..20.72 rows=5 width=26) (actual time=0.031..0.039 rows=5 loops=1)
  Buffers: shared hit=8
  ->  Index Scan using idx_perf_commandes_client_date on commandes  (actual ... rows=5 loops=1)
        Index Cond: ((client_id = 42) AND (date_commande >= '2026-07-01 00:00:00'))
        Buffers: shared hit=8
Execution Time: 0.056 ms
```

![tp4_05_dernieres_commandes_index_compose](captures/tp4_05_dernieres_commandes_index_compose.jpg)
*tp4_05 — dernieres commandes index compose*

| Mesure | Index simple | Index composé |
|---|---|---|
| Préparation (non comptée) | 0,299 ms | 0,088 ms |
| Exécution 1 | 0,342 ms | 0,058 ms |
| Exécution 2 | 0,328 ms | 0,097 ms |
| Exécution 3 | 0,427 ms | 0,056 ms |
| **Médiane** | **0,342 ms** | **0,058 ms** |
| Parcours | Bitmap Index Scan, Bitmap Heap Scan, **Sort**, Limit | **Index Scan**, Limit (pas de tri) |
| Blocs | 203 | 8 |
| Lignes lues dans la table | 200 (dont 99 écartées) | 5 |

Le plan a changé de nature. Les deux conditions (`client_id`, puis la plage de dates) sont dans l'`Index Cond`. L'index fournit directement les lignes dans l'ordre `date_commande DESC`, et PostgreSQL **s'arrête après 5 lignes**. Résultat : plus de tri, 8 blocs lus au lieu de 203, et un gain d'environ 6 fois sur la médiane (0,342 / 0,058). Le gain relatif est plus faible qu'au 30/11 parce que le cas « index simple » est lui-même déjà très rapide une fois les pages en cache ; c'est la réduction des blocs lus (÷ 25) qui compte sur une base chargée.

## 6. Quand un index n'aide pas (étape 10)

`EXPLAIN (ANALYZE, BUFFERS) SELECT SUM(montant) FROM atelier_perf.commandes;` (capture `tp4_06_sum_seq_scan.jpg`) donne le plan `Finalize Aggregate → Gather → Partial Aggregate → Parallel Seq Scan` sur les 5 556 blocs (`hit=1734 read=3822`). Exécutions : 18,043 / 19,478 / 19,214 ms, soit une médiane de **19,214 ms**.

![tp4_06_sum_seq_scan](captures/tp4_06_sum_seq_scan.jpg)
*tp4_06 — sum seq scan*

**L'index sur `client_id` peut-il éviter de lire les montants de toutes les lignes ?** Non. La requête a besoin du montant de chacune des 200 000 lignes, et aucun index ne contient `montant`. Passer par un index ajouterait des lectures sans en éviter aucune. Le parcours séquentiel, ici parallélisé, est donc le bon choix.

## 7. Coût des index (étape 11)

Capture : `tp4_07_taille_apres_index.jpg` (index recréés le 03/12, tailles identiques).

![tp4_07_taille_apres_index](captures/tp4_07_taille_apres_index.jpg)
*tp4_07 — taille apres index*

| Index | Taille |
|---|---|
| idx_perf_commandes_client_date | 6 184 kB |
| commandes_pkey | 4 408 kB |
| idx_perf_commandes_client | 1 352 kB |

| | Table | Index | Total |
|---|---|---|---|
| Avant les index | 43 MB | 4 408 kB | 48 MB |
| Après les deux index | 43 MB | 12 MB | 55 MB |

**Compromis.** Les deux recherches ciblées sont nettement plus rapides (×45 et ×6 sur la médiane) et lisent 27 et 25 fois moins de blocs. En contrepartie, on consomme **7 536 kB d'index en plus** (environ +7 MB, soit +15 % du total). Chaque `INSERT` ou modification de `client_id` / `date_commande` doit désormais mettre à jour deux index de plus, et leur création a pris quelques dizaines de millisecondes avec un verrou sur les écritures.

**L'index composé commençant par `client_id` peut-il servir à une recherche sur `client_id` seul ?** Oui. Un B-tree composé est utilisable sur son préfixe gauche, donc `idx_perf_commandes_client` devient en partie redondant. Il est cependant plus petit (1,3 MB contre 6,2 MB), donc un peu moins coûteux à parcourir. On ne le supprimerait qu'après analyse de l'ensemble des requêtes, par exemple avec `pg_stat_user_indexes.idx_scan`. Il est conservé dans ce TP, comme demandé.

## 8. Maintenance (étape 12)

- `SHOW autovacuum;` renvoie **on**.
- `VACUUM (ANALYZE) atelier_perf.commandes;` a été exécuté seul (Auto-commit) et a réussi en 172 ms.
- `ANALYZE` met à jour les statistiques utilisées par le planificateur. `VACUUM` rend réutilisable l'espace des versions de lignes mortes, sans réduire le fichier en général. Autovacuum automatise les deux et ne doit pas être désactivé.

## 9. Tablespace (étapes 13 à 16)

**compose.yaml** : le volume existant est conservé et deux lignes ont été ajoutées :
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

Commandes (preuve : `preuves/01_volume_tablespace.txt`) :
```bash
docker compose up -d        # volume créé ; conteneurs recréés ; données conservées (200 000 lignes)
docker compose ps
docker compose exec -u root postgres chown postgres:postgres /var/lib/postgresql/tablespaces/atelier
docker compose exec -u root postgres chmod 700 /var/lib/postgresql/tablespaces/atelier
# résultat : drwx------ postgres postgres /var/lib/postgresql/tablespaces/atelier
```

SQL (pgAdmin, Auto-commit) :
```sql
CREATE TABLESPACE tp4_stockage OWNER nova_admin LOCATION '/var/lib/postgresql/tablespaces/atelier';
ALTER INDEX atelier_perf.idx_perf_commandes_client_date SET TABLESPACE tp4_stockage;
ALTER TABLE atelier_perf.commandes SET TABLESPACE tp4_stockage;
```

**Preuve du déplacement** (capture `tp4_08_placement_tablespace.jpg`) :

| Objet | Type | Tablespace effectif | Fichier |
|---|---|---|---|
| commandes | table | **tp4_stockage** | `pg_tblspc/16604/PG_17_202406281/16389/16606` |
| idx_perf_commandes_client_date | index | **tp4_stockage** | `pg_tblspc/16604/PG_17_202406281/16389/16605` |
| idx_perf_commandes_client | index | pg_default | `base/16389/16602` |
| commandes_pkey | index | pg_default | `base/16389/16600` |

![tp4_08_placement_tablespace](captures/tp4_08_placement_tablespace.jpg)
*tp4_08 — placement tablespace*

- Le répertoire du tablespace occupe **50 Mo** (`du -sh`, preuve `preuves/02_taille_repertoire_tablespace.txt`).
- Déplacer la table **n'a pas** déplacé ses deux autres index.

**Vérifications après le déplacement :**
- `COUNT(*)` donne 200 000, et 200 pour le client 42.
- La requête optimisée utilise toujours `Index Scan using idx_perf_commandes_client_date` avec 8 blocs (capture `tp4_09_plan_apres_deplacement.jpg`). La première exécution montre `shared read=8`, car les fichiers venaient d'être réécrits et n'étaient plus en cache. Les suivantes reviennent à `shared hit=8` en 0,05 ms.

  ![tp4_09_plan_apres_deplacement](captures/tp4_09_plan_apres_deplacement.jpg)
  *tp4_09 — plan apres deplacement*

**Ce que le déplacement démontre réellement :** on sait **placer** des objets précis (table, index) dans un emplacement choisi, et les données comme les plans restent intacts. Il ne démontre **aucun gain de performance** : les deux volumes Docker sont sur le même disque de l'hôte, et une seule mesure, influencée par le cache, ne permet pas de comparer des supports.

## 10. Retour au stockage initial (étape 17)

```sql
ALTER TABLE atelier_perf.commandes SET TABLESPACE pg_default;
ALTER INDEX atelier_perf.idx_perf_commandes_client_date SET TABLESPACE pg_default;
DROP TABLESPACE tp4_stockage;
SELECT spcname FROM pg_tablespace WHERE spcname = 'tp4_stockage';
```

Preuve (capture `tp4_10_retour_stockage_initial.jpg` ; répertoire vide : `preuves/03_repertoire_tablespace_vide.txt`) :
- Il ne reste que `pg_default` et `pg_global`.
- Les 4 objets d'`atelier_perf` sont dans `pg_default`.
- Le répertoire du volume est vide.
- `atelier_perf.commandes` contient toujours 200 000 lignes, et les données `ventes` sont intactes.

![tp4_10_retour_stockage_initial](captures/tp4_10_retour_stockage_initial.jpg)
*tp4_10 — retour stockage initial*

Le volume `postgres_tablespace` reste déclaré dans Compose, sans être utilisé.

## 11. Mini-exercice : placement sur les supports de Nova Services

| Données | Support | Justification |
|---|---|---|
| Tables actives (`ventes`, commandes récentes) et index très utilisés | **SSD local** | Latence faible pour les lectures aléatoires (Index Scan) et les écritures concurrentes |
| WAL (`pg_wal`) | **SSD local**, idéalement une partition dédiée | Écritures séquentielles et synchrones à chaque `COMMIT` : leur latence conditionne celle des transactions |
| Archives peu consultées (commandes des années passées, tables d'historique) | **Disque grande capacité**, via un tablespace dédié | Gros volume, accès rares, la lenteur est acceptable et libère de la place sur le SSD |
| Sauvegardes (`pg_dump`, `globals`, archives WAL si on met en place du PITR) | **Stockage de sauvegarde indépendant** | Ne pas partager de défaillance avec le serveur (TP3) ; à compléter par une copie hors site |

**Mesures à faire avant de déplacer des données :**
- taille et croissance des tables et des index (`pg_total_relation_size`) ;
- fréquence d'accès (`pg_stat_user_tables` : `seq_scan`, `idx_scan`, `n_tup_ins/upd`) et taux de cache (`blks_hit` / `blks_read`) ;
- latence et IOPS de chaque disque (`fio`, `iostat`), avec une charge représentative et des mesures répétées ;
- impact du verrou pendant `ALTER … SET TABLESPACE` (fenêtre de maintenance) ;
- adaptation de la stratégie de sauvegarde pour couvrir le nouveau tablespace.

## 12. Questions de compréhension

1. **Pourquoi générer un volume de données important ?**
   Sur quelques lignes, tout tient dans une page : un parcours séquentiel est instantané et le planificateur ignore les index. Avec 200 000 lignes (43 MB), les écarts entre les plans deviennent mesurables et le planificateur choisit comme en production.
2. **Différence entre EXPLAIN et EXPLAIN ANALYZE ?**
   `EXPLAIN` montre le plan choisi et ses **estimations** sans exécuter la requête. `EXPLAIN ANALYZE` **exécute** réellement la requête et ajoute les temps et lignes réels (et les blocs avec `BUFFERS`). Sur un `UPDATE` ou un `DELETE`, il modifie donc les données.
3. **Pourquoi le coût estimé n'est-il pas une durée en millisecondes ?**
   C'est une unité interne et arbitraire, calculée à partir de paramètres (`seq_page_cost = 1`, `random_page_cost`, `cpu_tuple_cost`…) et des statistiques. Elle sert à **comparer** des plans entre eux, pas à prédire un temps : le temps réel dépend du matériel, du cache et de la charge.
4. **À quoi sert ANALYZE ?**
   À collecter des statistiques sur la distribution des valeurs (valeurs fréquentes, histogrammes, nombre de valeurs distinctes). Le planificateur s'en sert pour estimer la sélectivité des conditions. Ici, l'estimation de 199 lignes pour le client 42 était très proche des 200 réelles. `ANALYZE` ne crée pas d'index et ne réécrit pas la requête.
5. **Pourquoi l'index de clé primaire ne suffit-il pas pour rechercher un client ?**
   Il est trié sur `id`, pas sur `client_id`. Pour trouver `client_id = 42`, il faudrait de toute façon examiner toutes les entrées, d'où le parcours séquentiel avec `Rows Removed by Filter: 66600` par processus.
6. **Intérêt de l'index (client_id, date_commande) ?**
   Les entrées sont rangées par client, puis par date décroissante. Pour « les 5 dernières commandes du client 42 depuis juillet », PostgreSQL descend directement au bon endroit, lit les entrées dans l'ordre voulu et s'arrête à 5. Plus de tri ni de filtre : 8 blocs au lieu de 203.
7. **Pourquoi un parcours séquentiel n'est-il pas nécessairement un problème ?**
   Quand une requête a besoin d'une grande partie de la table (`SUM(montant)` sur 100 % des lignes), la lecture séquentielle, contiguë et parallélisable, est la plus efficace. Un index ajouterait des lectures aléatoires. Ce n'est un problème que lorsqu'on lit toute la table pour ne garder que quelques lignes.
8. **Quels sont les coûts d'un index ?**
   L'espace disque et mémoire (+7,4 MB ici), la maintenance à chaque `INSERT`, `UPDATE` de colonne indexée ou `DELETE` (avec VACUUM), le temps et le verrou pendant la création, et du travail en plus pour le planificateur et les sauvegardes et restaurations.
9. **Pourquoi répéter les mesures ?**
   Une mesure isolée varie selon le cache (le 30/11, la 1re exécution à froid donnait 21,6 ms contre environ 13 ms ensuite ; le 03/12, la préparation de `SUM` a pris 25,0 ms contre 18 à 19,5 ms ensuite), la charge de la machine et le parallélisme. La médiane de plusieurs exécutions donne une valeur représentative et écarte les valeurs aberrantes.
10. **Deux volumes Docker correspondent-ils nécessairement à deux disques ?**
    Non. Par défaut, ce sont deux répertoires sous `/var/lib/docker/volumes` sur le **même** système de fichiers de l'hôte. Pour avoir des supports distincts, il faut monter explicitement des disques différents (bind mount ou driver de volume).
11. **Déplacer une table déplace-t-il automatiquement ses index ?**
    Non. `ALTER TABLE … SET TABLESPACE` ne déplace que la table (et son TOAST). Après le déplacement, `commandes_pkey` et `idx_perf_commandes_client` étaient restés dans `pg_default`. Chaque index se déplace avec `ALTER INDEX … SET TABLESPACE`.
12. **Pourquoi intégrer les tablespaces à la stratégie de sauvegarde ?**
    Les fichiers d'un tablespace sont hors du répertoire de données (`pg_tblspc` ne contient que des liens). Une sauvegarde physique qui ne couvrirait que `postgres_data` serait incomplète et inutilisable. Une restauration logique doit aussi connaître les tablespaces référencés, ou être lancée avec `--no-tablespaces` pour tout remettre dans `pg_default`.

## 13. Recommandation finale pour Nova Services

1. Le traitement coûteux était la recherche des commandes d'un client : un parcours complet de la table (5 556 blocs, environ 13,5 ms) pour en garder 0,1 %. Ce coût augmente avec le volume de données.
2. Créer en production l'index composé `(client_id, date_commande DESC)`. Il sert à la fois à la recherche par client et à l'affichage des dernières commandes, sans tri, avec un gain d'environ 6 fois sur la médiane (et ×45 pour la recherche simple par index) et 25 fois moins de blocs lus.
3. Sur une table en production, le créer avec `CREATE INDEX CONCURRENTLY` pour ne pas bloquer les écritures, puis lancer `ANALYZE`.
4. Ne pas ajouter d'index « par précaution ». Surveiller `pg_stat_user_indexes.idx_scan` et supprimer l'index simple `(client_id)` s'il n'est plus utilisé, car l'index composé le couvre.
5. Laisser autovacuum actif et toujours contrôler un changement par `EXPLAIN (ANALYZE, BUFFERS)` avec des mesures répétées (médiane), jamais avec une seule exécution.
6. Réserver les tablespaces à une vraie séparation de supports : SSD pour les données actives et les WAL, disque de capacité pour l'historique. Les intégrer à la sauvegarde, et mesurer les disques (latence, IOPS) avant tout déplacement.

## 14. État en fin de TP

- `atelier_perf.commandes` (200 000 lignes) et ses trois index sont conservés dans `pg_default` pour le TP5.
- Le tablespace `tp4_stockage` est supprimé. Le volume `postgres_tablespace` reste déclaré dans `compose.yaml`, vide.
- Les tables `ventes` sont intactes.
- Pour arrêter l'environnement : `docker compose stop`.
