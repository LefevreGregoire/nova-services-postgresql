# TP5 — Superviser PostgreSQL et traiter un incident

**Entreprise :** Nova Services — **Base :** `nova_services` — **Instance :** PostgreSQL 17.12 (Docker) — **Date :** 03/12/2026

**Outil utilisé :** toutes les commandes SQL ont été exécutées dans le **Query Tool de pgAdmin 4** (http://127.0.0.1:8085). Le terminal n'a servi qu'aux commandes qui ne sont pas du SQL : `pg_isready`, `df`, `docker stats`, `docker compose logs`, `ls backups/`.

**Preuves :**
- `sql/05_supervision.sql` : script de création du compte de supervision (sans mot de passe).
- `sql/05_tableau_alertes.sql` : requête du tableau d'alertes.
- `captures/tp5_01` à `tp5_31` : captures pgAdmin de chaque étape.
- `preuves/` : sorties des commandes terminal (`01_disponibilite_pg_isready.txt`, `02_disque_conteneurs_sauvegarde.txt`, `03_journaux_postgres.txt`).

> **Protocole :** quatre onglets Query Tool sont ouverts dans pgAdmin.
> - **Nova Services** (`nova_admin`) pour les vérifications d'administration.
> - **Session A** et **Session B** sur le serveur « Nova — Application » (`nova_app`).
> - **Session C** sur le serveur « Nova — Supervision » (`nova_monitor`).
>
> Chaque session commence par `SET application_name = '…'` pour être reconnaissable dans `pg_stat_activity`. pgAdmin n'a pas d'équivalent à `\watch` : le tableau d'alertes est **relancé à la main** depuis C à chaque point de contrôle. Une colonne `heure_utc` (`clock_timestamp()`) horodate chaque résultat.
>
> **Heures :** toutes les heures sont en **UTC**, comme le serveur et ses journaux.
>
> **Particularités de pgAdmin :**
> - Après chaque exécution, pgAdmin lance sa propre requête de catalogue (`SELECT oid, pg_catalog.format_type(…)`). C'est donc elle qui apparaît comme « dernière requête » dans `pg_stat_activity.query`.
> - Le mode auto-commit est actif, mais un `BEGIN` explicite garde la transaction ouverte d'une exécution à l'autre. Une icône d'horloge sur la barre de connexion le signale.

---

## 1. Vérifier l'environnement (étape 1)

Captures : `tp5_01_environnement.jpg`, `tp5_02_produit_reference.jpg` (onglet `nova_admin`).

![tp5_01_environnement](captures/tp5_01_environnement.jpg)
*tp5_01 — environnement*

![tp5_02_produit_reference](captures/tp5_02_produit_reference.jpg)
*tp5_02 — produit reference*

| Contrôle | Résultat |
|---|---|
| `current_database()`, `current_user` | `nova_services`, `nova_admin` |
| Version | PostgreSQL 17.12 |
| Produit de simulation | `id = 1`, `Clavier`, **stock = 40** (valeur de référence) |
| `has_column_privilege('nova_app', 'ventes.produits', 'stock', 'UPDATE')` | `true` |

## 2. Compte de supervision (étape 2)

Script : `sql/05_supervision.sql`. Capture : `tp5_03_compte_supervision.jpg`.

![tp5_03_compte_supervision](captures/tp5_03_compte_supervision.jpg)
*tp5_03 — compte supervision*

```sql
CREATE ROLE nova_monitor
    LOGIN
    INHERIT
    NOSUPERUSER
    NOCREATEDB
    NOCREATEROLE
    NOREPLICATION
    NOBYPASSRLS;

GRANT CONNECT ON DATABASE nova_services TO nova_monitor;
GRANT pg_monitor TO nova_monitor;
```

Le mot de passe a été défini à part, en dehors du script (variable `NOVA_MONITOR_PASSWORD` dans `.env`, qui n'est pas versionné). Dans pgAdmin, il a été saisi à la main lors de la création du serveur « Nova — Supervision ».

| Vérification (`pg_roles`, `pg_auth_members`, `has_*_privilege`) | Résultat |
|---|---|
| Attributs | seulement `rolcanlogin = true`. Les attributs superuser, createdb, createrole, replication et bypassrls sont à `false` |
| Appartenance | `{pg_monitor}` |
| `CONNECT` sur `nova_services` | `true` |
| `SELECT` sur `ventes.produits` | **`false`** |

Le compte peut **observer** l'instance mais pas lire les données métier. Un test depuis la session C le confirme : `SELECT count(*) FROM ventes.produits;` renvoie `ERROR: permission denied for schema ventes` (`tp5_07_supervision_sans_acces_metier.jpg`).

![tp5_07_supervision_sans_acces_metier](captures/tp5_07_supervision_sans_acces_metier.jpg)
*tp5_07 — supervision sans acces metier*

## 3. Sessions de travail (étapes 3 et 4)

Captures : `tp5_04_session_A.jpg`, `tp5_05_session_B.jpg`, `tp5_06_session_C_supervision.jpg`, `tp5_08_sessions_initiales.jpg`.

![tp5_04_session_A](captures/tp5_04_session_A.jpg)
*tp5_04 — session A*

![tp5_05_session_B](captures/tp5_05_session_B.jpg)
*tp5_05 — session B*

![tp5_06_session_C_supervision](captures/tp5_06_session_C_supervision.jpg)
*tp5_06 — session C supervision*

![tp5_08_sessions_initiales](captures/tp5_08_sessions_initiales.jpg)
*tp5_08 — sessions initiales*

| Session | Onglet pgAdmin / compte | `application_name` | PID |
|---|---|---|---|
| A | Nova — Application / `nova_app` | `tp5_session_a` | **915** |
| B | Nova — Application / `nova_app` | `tp5_session_b` | **924** |
| C | Nova — Supervision / `nova_monitor` | `tp5_supervision` | 897 |

Sessions A et B : `SET statement_timeout = '5min';` et `SET idle_in_transaction_session_timeout = '10min';` (garde-fous du sujet).

Les PID sont tous différents : chaque onglet Query Tool a sa propre connexion, donc son propre processus serveur.

Observation initiale depuis C (`pg_stat_activity`) :
- A et B sont `idle`, avec `Client / ClientRead` : elles attendent une commande.
- Leur colonne `query` contient la **dernière** requête exécutée. Ici, c'est la requête de catalogue de pgAdmin, pas une commande de l'utilisateur.
- La seule session `active` est C, celle qui fait la mesure.

## 4. Disponibilité (étape 5)

Preuve : `preuves/01_disponibilite_pg_isready.txt`.

```
$ docker compose exec -T postgres pg_isready -h 127.0.0.1 -U nova_monitor -d nova_services
127.0.0.1:5432 - accepting connections      (code retour 0)
```

`pg_isready` dit seulement que le serveur accepte les connexions : il ne vérifie ni le mot de passe ni les droits. La connexion réelle de `nova_monitor` dans pgAdmin valide l'authentification. Elle est visible sur `tp5_06` (`current_user = nova_monitor`).

## 5. Tableau d'alertes (étape 6)

Requête : `sql/05_tableau_alertes.sql`, exécutée depuis C. Une colonne `heure_utc` est ajoutée sur les captures, et la colonne d'état est nommée `etat_indicateur`. La requête calcule trois indicateurs sur les sessions clientes de la base, en excluant la session qui observe :

| Indicateur | Condition |
|---|---|
| Requêtes actives > 10 secondes | `state = 'active'` et `clock_timestamp() - query_start > 10 s` |
| Sessions bloquées | `cardinality(pg_blocking_pids(pid)) > 0` |
| Transactions inactives > 30 secondes | `state LIKE 'idle in transaction%'` et `clock_timestamp() - state_change > 30 s` |

Sans incident, à 10:38:20 (`tp5_09_tableau_alertes_initial.jpg`) :

| Indicateur | Nombre | État |
|---|---|---|
| Requêtes actives > 10 secondes | 0 | OK |
| Sessions bloquées | 0 | OK |
| Transactions inactives > 30 secondes | 0 | OK |

![tp5_09_tableau_alertes_initial](captures/tp5_09_tableau_alertes_initial.jpg)
*tp5_09 — tableau alertes initial*

## 6. Détecter une requête longue (étape 7)

Session A : `SELECT pg_sleep(60);`. pgAdmin affiche « Waiting for the query to complete… » (`tp5_10_requete_longue_A_en_cours.jpg`).

![tp5_10_requete_longue_A_en_cours](captures/tp5_10_requete_longue_A_en_cours.jpg)
*tp5_10 — requete longue A en cours*

| Heure | Observation depuis C | Capture |
|---|---|---|
| 10:38:48 | A (915) : `active`, `Timeout / PgSleep`, durée **00:00:12** | `tp5_11_requete_longue_activite.jpg` |
| 10:39:02 | Tableau : **Requêtes actives > 10 s = 1 ALERTE** | `tp5_12_requete_longue_alerte.jpg` |
| ≈ 10:39:37 | A : requête terminée en **00:01:00.741** | `tp5_13_requete_longue_terminee.jpg` |
| 10:39:50 | Tableau : retour à **OK** sur les trois indicateurs | `tp5_14_requete_longue_retour_ok.jpg` |

![tp5_11_requete_longue_activite](captures/tp5_11_requete_longue_activite.jpg)
*A (915) : `active`, `Timeout / PgSleep`, durée 00:00:12 (tp5_11 — requete longue activite)*

![tp5_12_requete_longue_alerte](captures/tp5_12_requete_longue_alerte.jpg)
*Tableau : Requêtes actives > 10 s = 1 ALERTE (tp5_12 — requete longue alerte)*

![tp5_13_requete_longue_terminee](captures/tp5_13_requete_longue_terminee.jpg)
*A : requête terminée en 00:01:00.741 (tp5_13 — requete longue terminee)*

![tp5_14_requete_longue_retour_ok](captures/tp5_14_requete_longue_retour_ok.jpg)
*Tableau : retour à OK sur les trois indicateurs (tp5_14 — requete longue retour ok)*

On voit l'état `active`, la requête `SELECT pg_sleep(60);`, une durée qui augmente et une attente de type `Timeout / PgSleep`, c'est-à-dire le sommeil demandé.

**Cette requête longue démontre-t-elle un problème d'index ou une saturation du processeur ?**
Non. La session est `active` mais elle **attend** volontairement (`wait_event = PgSleep`). Elle ne consomme quasiment pas de CPU et ne lit aucune table. Une durée élevée ne suffit pas à identifier la cause. Il faut regarder l'événement d'attente, puis le plan d'exécution (méthode du TP4), avant de conclure.

## 7. Créer un blocage entre deux sessions (étape 8)

**Session A (PID 915), à 10:40:10** (`tp5_15_blocage_A_update.jpg`) :
```sql
BEGIN;

UPDATE ventes.produits
SET stock = stock + 1
WHERE nom = 'Clavier'
RETURNING id, nom, stock, clock_timestamp()::time(0) AS heure_utc;
```

![tp5_15_blocage_A_update](captures/tp5_15_blocage_A_update.jpg)
*tp5_15 — blocage A update*

Résultat : `1 | Clavier | 41 | 10:40:10`. La transaction reste ouverte (icône d'horloge sur la barre de connexion).

**Session B (PID 924), vers 10:40:15 :** la même commande **reste en attente**. pgAdmin affiche « Waiting for the query to complete… » sans aucun résultat (`tp5_16_blocage_B_en_attente.jpg`).

![tp5_16_blocage_B_en_attente](captures/tp5_16_blocage_B_en_attente.jpg)
*tp5_16 — blocage B en attente*

A détient un verrou sur la ligne `id = 1` jusqu'à la fin de sa transaction. B veut modifier la même ligne et doit donc attendre que A valide ou annule.

## 8. Identifier le responsable du blocage (étape 9)

Depuis C, à **10:41:07** (`tp5_18_blocage_identification.jpg`) :

| pid | application_name | state | attente | sessions_bloquantes | duree_transaction |
|---|---|---|---|---|---|
| **915** | tp5_session_a | **idle in transaction** | Client / ClientRead | `{}` | 00:00:57 |
| **924** | tp5_session_b | **active** | **Lock / transactionid** | **`{915}`** | 00:00:52 |

![tp5_18_blocage_identification](captures/tp5_18_blocage_identification.jpg)
*tp5_18 — blocage identification*

- B est `active`, mais elle attend un verrou (`Lock / transactionid`) : `pg_blocking_pids(924) = {915}`.
- A est `idle in transaction` : elle n'exécute rien mais garde sa transaction, et donc son verrou.
- Sa colonne `query` ne montre pas l'`UPDATE` responsable : elle montre la **dernière** requête, ici celle que pgAdmin lance après chaque exécution. C'est un piège classique : il faut se fier à l'état et à `pg_blocking_pids`, pas au texte de la requête.

Complément avec `pg_locks`, à la même heure (`tp5_20_blocage_pg_locks.jpg`) :

| pid | session | locktype | mode | granted | transactionid |
|---|---|---|---|---|---|
| 915 | A | transactionid | ExclusiveLock | true | 903 |
| 924 | B | transactionid | ExclusiveLock | true | 904 |
| 924 | B | tuple | ExclusiveLock | true | — |
| 924 | B | transactionid | **ShareLock** | **false** | **903** |

![tp5_20_blocage_pg_locks](captures/tp5_20_blocage_pg_locks.jpg)
*tp5_20 — blocage pg locks*

Lecture :
- B a obtenu le verrou sur le tuple.
- Elle demande ensuite un `ShareLock` sur la transaction **903**, celle de A. Ce verrou est **non accordé** : B attend la fin de la transaction de A.

**Évolution du tableau d'alertes** (relancé à la main depuis C) :

| Heure | Requêtes actives > 10 s | Sessions bloquées | Transactions inactives > 30 s | Capture |
|---|---|---|---|---|
| 10:39:50 | OK | OK | OK | `tp5_14` |
| 10:40:27 | **1 ALERTE** (B attend depuis plus de 10 s) | **1 ALERTE** | OK (A inactive depuis 17 s seulement) | `tp5_17_blocage_deux_alertes.jpg` |
| 10:41:11 | 1 ALERTE | 1 ALERTE | **1 ALERTE** (A inactive depuis plus de 30 s) | `tp5_19_blocage_trois_alertes.jpg` |
| 10:41:54 | OK | OK | OK (après les ROLLBACK) | `tp5_25_resolution_alertes_ok.jpg` |

![tp5_17_blocage_deux_alertes](captures/tp5_17_blocage_deux_alertes.jpg)
*1 ALERTE (B attend depuis plus de 10 s) (tp5_17 — blocage deux alertes)*

![tp5_19_blocage_trois_alertes](captures/tp5_19_blocage_trois_alertes.jpg)
*1 ALERTE (tp5_19 — blocage trois alertes)*

![tp5_25_resolution_alertes_ok](captures/tp5_25_resolution_alertes_ok.jpg)
*OK (tp5_25 — resolution alertes ok)*

**Un seul incident a donc déclenché les trois alertes.** C'est une attente simple (B attend A), pas un deadlock :
- un deadlock serait un cycle, avec A qui attend B pendant que B attend A ;
- PostgreSQL détecte un deadlock de lui-même et annule l'une des deux transactions.

## 9. Résoudre le blocage (étape 10)

| Heure | Action | Effet | Capture |
|---|---|---|---|
| 10:41:30 | `ROLLBACK;` dans A | modification de A annulée, verrou libéré | `tp5_21_resolution_rollback_A.jpg` |
| 10:41:30 | l'`UPDATE` de B se termine | `1 | Clavier | 41 | 10:41:30`, après **00:01:16.800** d'attente. B a modifié la valeur d'origine (40) | `tp5_22_resolution_B_debloquee.jpg` |
| 10:41:38 | `ROLLBACK;` dans B, puis `SELECT` | modification de B annulée, **stock = 40** | `tp5_23_resolution_rollback_B_stock_40.jpg` |

![tp5_21_resolution_rollback_A](captures/tp5_21_resolution_rollback_A.jpg)
*`ROLLBACK;` dans A (tp5_21 — resolution rollback A)*

![tp5_22_resolution_B_debloquee](captures/tp5_22_resolution_B_debloquee.jpg)
*l'`UPDATE` de B se termine (tp5_22 — resolution B debloquee)*

![tp5_23_resolution_rollback_B_stock_40](captures/tp5_23_resolution_rollback_B_stock_40.jpg)
*`ROLLBACK;` dans B, puis `SELECT` (tp5_23 — resolution rollback B stock 40)*

Vérification depuis C :
- à 10:41:51, A et B sont `idle`, avec `sessions_bloquantes = {}` et sans transaction ouverte (`tp5_24_resolution_sessions_idle.jpg`) ;

  ![tp5_24_resolution_sessions_idle](captures/tp5_24_resolution_sessions_idle.jpg)
  *tp5_24 — resolution sessions idle*

- à 10:41:54, les trois indicateurs sont à **OK** (`tp5_25`).

## 10. Limiter l'attente avec lock_timeout (étape 11)

- A : `BEGIN;` puis `UPDATE ventes.produits SET stock = stock + 1 WHERE nom = 'Clavier' …;`. La transaction reste ouverte.
- B : la séquence suivante.

```sql
SET lock_timeout = '5s';

BEGIN;

UPDATE ventes.produits
SET stock = stock + 1
WHERE nom = 'Clavier';
```

Onglet *Messages* de B (`tp5_26_lock_timeout_erreur.jpg`) : **Query complete 00:00:05.031**.

![tp5_26_lock_timeout_erreur](captures/tp5_26_lock_timeout_erreur.jpg)
*tp5_26 — lock timeout erreur*

```
ERROR:  canceling statement due to lock timeout
CONTEXT:  while updating tuple (0,1) in relation "produits"
SQL state: 55P03
```

L'`UPDATE` de B est annulé au bout de **5 s** d'attente. La transaction de B passe alors en erreur : l'icône de connexion change, et la commande suivante renvoie `current transaction is aborted, commands ignored until end of transaction block` (SQL state `25P02`, capture `tp5_27_lock_timeout_transaction_avortee.jpg`). Cela dure jusqu'au `ROLLBACK`.

![tp5_27_lock_timeout_transaction_avortee](captures/tp5_27_lock_timeout_transaction_avortee.jpg)
*tp5_27 — lock timeout transaction avortee*

Nettoyage (`tp5_28_lock_timeout_rollback_reset.jpg`, `tp5_29_etat_final_stock_40.jpg`) :
- `ROLLBACK` dans B ;
- dans B, `RESET lock_timeout`, `RESET statement_timeout` et `RESET idle_in_transaction_session_timeout` : `current_setting()` renvoie `0` pour les trois ;
- `ROLLBACK` dans A, puis les mêmes `RESET` : le stock relu vaut **40**.

![tp5_28_lock_timeout_rollback_reset](captures/tp5_28_lock_timeout_rollback_reset.jpg)
*tp5_28 — lock timeout rollback reset*

![tp5_29_etat_final_stock_40](captures/tp5_29_etat_final_stock_40.jpg)
*tp5_29 — etat final stock 40*

| Paramètre | Ce qu'il limite | Conséquence quand la limite est atteinte |
|---|---|---|
| `lock_timeout` | le temps d'attente pour **acquérir un verrou** | la commande est annulée |
| `statement_timeout` | la durée **totale** d'une commande (attente comprise) | la commande est annulée |
| `idle_in_transaction_session_timeout` | l'inactivité dans une **transaction ouverte** | la **session** est fermée et sa transaction annulée |

**Le timeout corrige-t-il la transaction qui bloque les autres ?**
Non. Il protège la session qui attend : B échoue vite au lieu de rester bloquée. Mais A garde son verrou. La cause, une transaction laissée ouverte, doit être traitée à part.

## 11. Annuler une requête ou fermer une session ?

| Fonction | Effet | Limite |
|---|---|---|
| `pg_cancel_backend(pid)` | annule la **requête en cours** | la transaction reste ouverte (en erreur) et ses verrous restent posés jusqu'au `ROLLBACK`. Sans effet sur une session `idle in transaction`, qui n'a aucune requête en cours |
| `pg_terminate_backend(pid)` | **ferme la session** | toutes ses transactions non validées sont annulées. Impact sur l'application (erreur côté client) |

Ici, les sessions étaient accessibles : la bonne résolution était un `ROLLBACK` propre dans chacune.

Si A n'avait pas été joignable (poste client planté, application figée), la seule façon de libérer le verrou aurait été `pg_terminate_backend(915)`, avec trois conditions :
- un compte autorisé ;
- le **bon PID** ;
- l'impact métier évalué au préalable.

Dans pgAdmin, l'équivalent graphique est le bouton « Terminate session » du *Dashboard* du serveur. `nova_monitor` n'a volontairement aucun droit pour interrompre d'autres sessions : il n'est pas membre de `pg_signal_backend`.

## 12. Taille et maintenance (étape 12)

Captures : `tp5_30_taille_base.jpg`, `tp5_31_maintenance_tables.jpg` (depuis C, `nova_monitor`). Preuve terminal : `preuves/02_disque_conteneurs_sauvegarde.txt`.

![tp5_30_taille_base](captures/tp5_30_taille_base.jpg)
*tp5_30 — taille base*

![tp5_31_maintenance_tables](captures/tp5_31_maintenance_tables.jpg)
*tp5_31 — maintenance tables*

**Taille de la base :** `nova_services` occupe **63 MB**. L'essentiel vient de `atelier_perf.commandes`, créée au TP4.

| Schéma | Table | Lignes vivantes (est.) | Anciennes versions (est.) | last_vacuum | last_autovacuum | last_analyze | last_autoanalyze |
|---|---|---|---|---|---|---|---|
| atelier_perf | commandes | 200 000 | 0 | 30/11 14:06 | 30/11 14:02 | 30/11 14:06 | 30/11 14:02 |
| ventes | lignes_commande | 7 | 2 | — | — | — | — |
| ventes | clients | 6 | 4 | — | — | — | — |
| ventes | produits | 5 | **10** | — | — | — | — |
| ventes | commandes | 5 | 3 | — | — | — | — |

- Les 10 anciennes versions sur `ventes.produits` viennent des `UPDATE` du TP, annulés ou rejoués. Avec MVCC, un `ROLLBACK` laisse des versions mortes que VACUUM nettoiera.
- Les dates `NULL` sur `ventes` ne signalent pas un problème : ces tables sont minuscules et restent sous le seuil de déclenchement d'autovacuum (50 lignes + 20 % de la table).

**Espace disque et ressources** (terminal, 10:43:38) :
```
$ docker compose exec postgres df -h /var/lib/postgresql/data
/dev/nvme0n1p4  413G  341G   51G  88% /var/lib/postgresql/data

$ docker stats --no-stream   (conteneurs du projet)
nova-services-db-pgadmin-1    0.03%   242.7MiB / 30.13GiB   0.79%
nova-services-db-postgres-1   0.00%   42.68MiB / 30.13GiB   0.14%
```

> ⚠️ **Alerte espace libre :** le volume Docker est sur la partition de l'hôte, qui n'a plus que **12 %** d'espace libre (51 Go). Le seuil pédagogique de 20 % est franchi.
> - La base n'en est pas la cause (63 MB) : elle partage ce disque avec les autres conteneurs de la machine.
> - En production, il faudrait libérer de l'espace ou déplacer les données vers un volume dédié.

`pg_database_size` donne la place **utilisée** par la base, pas l'espace **libre** du disque : les deux mesures se complètent.

**Ancienneté de la sauvegarde :** la dernière sauvegarde (`backups/nova_services_20261130_144031.dump`, TP3) date du 30/11 à 14:40, soit **3 jours**. Avec une stratégie quotidienne, cet indicateur serait en alerte.

## 13. Journaux (étape 13)

Preuve : `preuves/03_journaux_postgres.txt` (`docker compose logs --since=2026-12-03T10:37:00Z postgres`).

| Heure (UTC) | PID | Message | Interprétation |
|---|---|---|---|
| 10:37:49.319 | 897 | `ERROR: permission denied for schema ventes` + `STATEMENT: SELECT count(*) FROM ventes.produits;` | test volontaire : `nova_monitor` (session C) ne lit pas les données métier |
| **10:42:24.240** | **924** | **`ERROR: canceling statement due to lock timeout`** + `CONTEXT: while updating tuple (0,1) in relation "produits"` + `STATEMENT: SET lock_timeout = '5s'; BEGIN; UPDATE ventes.produits …` | **l'erreur produite par `lock_timeout` est bien journalisée**, avec le PID de B |
| 10:42:35.753 | 924 | `ERROR: current transaction is aborted, commands ignored until end of transaction block` | conséquence : transaction en erreur jusqu'au `ROLLBACK` |
| 10:43:12 | 27 | `checkpoint starting: time` / `checkpoint complete` | checkpoint périodique normal |

Points à retenir :
- Aucune erreur d'authentification n'apparaît.
- L'attente de B pendant l'étape 8 (1 min 16 s) n'a laissé **aucune trace** dans les journaux, car `log_lock_waits` est désactivé par défaut. On ne l'a vue que grâce à `pg_stat_activity`.
- Comme pgAdmin envoie tout le contenu de l'éditeur en une seule fois, la ligne `STATEMENT` contient le script complet de l'onglet.
- Les journaux peuvent contenir des requêtes avec leurs valeurs : seuls les extraits utiles sont repris ici.

## 14. Fiche d'incident (étape 14)

| Élément | Réponse |
|---|---|
| **Identifiant** | INC-TP5-01, 03/12/2026 |
| **Symptôme** | La modification du stock du produit « Clavier » par l'application reste en attente, sans erreur ni résultat (« Waiting for the query to complete… ») |
| **Détection** | Tableau d'alertes relancé depuis la session de supervision : « Sessions bloquées = 1 » et « Requêtes actives > 10 s = 1 », puis « Transactions inactives > 30 s = 1 » |
| **Heure de détection** | **10:40:27** UTC (premier contrôle après le lancement de l'`UPDATE` de B, vers 10:40:15). Diagnostic confirmé à **10:41:07** (`pg_blocking_pids`) et avec `pg_locks` |
| **Session affectée** | PID **924**, `tp5_session_b` (`nova_app`) : `active`, attente `Lock / transactionid` sur `UPDATE ventes.produits … WHERE nom = 'Clavier'` |
| **Session responsable** | PID **915**, `tp5_session_a` (`nova_app`) : `idle in transaction` depuis 10:40:10, `pg_blocking_pids(924) = {915}`, transaction 903 |
| **Cause** | La transaction A a modifié la ligne `Clavier` puis est restée ouverte sans `COMMIT` ni `ROLLBACK`. Elle a gardé le verrou de ligne, que B attend |
| **Action** | Annulation contrôlée : `ROLLBACK` dans A à **10:41:30**. Le verrou est libéré et l'`UPDATE` de B se termine. Puis `ROLLBACK` dans B à 10:41:38 pour revenir à l'état initial. Pas besoin de `pg_terminate_backend`, car les sessions étaient joignables |
| **Heure de résolution** | **10:41:30** (fin du blocage). Retour à la normale vérifié à **10:41:54** |
| **Durée** | 1 min 16 s d'attente pour B, environ 1 min 20 s de transaction ouverte pour A |
| **Vérification** | `pg_blocking_pids` vide pour A et B, plus aucune session `idle in transaction`, tableau d'alertes entièrement à OK, stock du Clavier = **40** (valeur initiale) |
| **Prévention** | Transactions courtes avec `COMMIT`/`ROLLBACK` garantis dans le code, `lock_timeout` côté application, `idle_in_transaction_session_timeout` sur le rôle `nova_app`, alerte « sessions bloquées » surveillée en continu (voir le plan d'actions) |
| **Captures avant / après** | Avant : `tp5_18` (A `idle in transaction`, B bloquée par `{915}`), `tp5_19` (3 ALERTE), `tp5_20` (`pg_locks`, ShareLock non accordé). Après : `tp5_24` (aucun bloqueur), `tp5_25` (3 × OK), `tp5_23` (stock 40) |

**Différence entre symptôme et cause :**
- Le **symptôme** est ce que l'utilisateur et la supervision voient : l'`UPDATE` de B ne se termine pas, et B apparaît `active` depuis longtemps. Si on s'arrête là, on pourrait accuser B, une requête lente ou un problème d'index.
- La **cause** est ailleurs, dans une autre session qui ne fait rien : A, `idle in transaction`, garde un verrou.
- Agir sur le symptôme (annuler B, ajouter un timeout) ne règle rien tant que A reste ouverte. C'est `pg_blocking_pids` qui permet de remonter du symptôme jusqu'à la cause.

## 15. Plan d'actions préventif (étape 15)

| # | Risque | Action | Responsable | Indicateur | Seuil / fréquence | Procédure de réaction |
|---|---|---|---|---|---|---|
| 1 | Transaction laissée ouverte | Garantir `COMMIT`/`ROLLBACK` sur tous les chemins (succès et erreur : `try/finally`, gestionnaire de transaction du framework). Ajouter `ALTER ROLE nova_app SET idle_in_transaction_session_timeout = '60s';` | Équipe développement, et DBA pour le paramètre du rôle | Sessions `idle in transaction` (durée depuis `state_change`) | Alerte au-delà de 30 s, contrôle toutes les 5 s | Identifier le PID et l'application, contacter le responsable. Si la session est injoignable et bloque d'autres sessions : `pg_terminate_backend(pid)` par le DBA, puis consigner l'action dans une fiche d'incident |
| 2 | Attente excessive sur un verrou | `lock_timeout` adapté côté application (par ex. `ALTER ROLE nova_app SET lock_timeout = '5s'`), avec gestion de l'erreur et nouvelle tentative limitée dans le code | Équipe développement et DBA | Sessions bloquées (`cardinality(pg_blocking_pids(pid)) > 0`), erreurs `lock timeout` dans les journaux | Alerte dès 1 session bloquée, contrôle toutes les 5 s. Revue hebdomadaire du nombre d'erreurs | Remonter au PID bloquant avec `pg_blocking_pids` et traiter la transaction responsable (action 1). Activer `log_lock_waits = on` pour garder une trace des attentes de plus d'une seconde (`deadlock_timeout`) |
| 3 | Requête trop longue | Analyser le plan avec `EXPLAIN (ANALYZE, BUFFERS)` (méthode du TP4), mettre en place `statement_timeout` sur `nova_app` comme garde-fou, et activer `pg_stat_statements` pour suivre les requêtes les plus coûteuses | DBA | Requêtes `active` depuis plus de 10 s, en regardant aussi `wait_event` | Alerte au-delà de 10 s, contrôle toutes les 5 s | Regarder `wait_event` : `Lock` renvoie à l'action 2, `IO`/CPU à l'analyse du plan. `pg_cancel_backend(pid)` seulement si l'impact métier est confirmé |
| 4 | Saturation du stockage | Suivre l'espace libre et sa tendance, ainsi que `pg_database_size`. Libérer de l'espace ou donner aux données un volume dédié (aujourd'hui, **12 % libre** seulement sur la partition hôte) | Administrateur système | % d'espace libre de la partition qui porte le volume, croissance de la base | Alerte sous 20 % libre, critique sous 10 %. Contrôle toutes les 5 min, tendance hebdomadaire | Purger ou archiver (logs, images Docker, anciennes sauvegardes), agrandir ou déplacer le volume, vérifier ensuite que la base redémarre et que la sauvegarde fonctionne |
| 5 | Sauvegarde trop ancienne | Automatiser le `pg_dump` du TP3 (tâche planifiée), vérifier son empreinte et tester la restauration une fois par mois | Administrateur système et DBA | Âge du dernier dump réussi et vérifié (sha256) | Alerte au-delà de 26 h pour une sauvegarde quotidienne (aujourd'hui : 3 jours) | Relancer la sauvegarde à la main, analyser l'échec de la tâche, refaire un test de restauration sur une copie |
| 6 | Trop de connexions | Dimensionner et surveiller le pool côté application (par ex. PgBouncer), avec une limite par rôle : `ALTER ROLE nova_app CONNECTION LIMIT 50` | DBA et équipe développement | `count(*)` de `pg_stat_activity` comparé à `max_connections` | Alerte au-delà de 80 % de `max_connections`, contrôle toutes les minutes | Repérer l'application qui consomme les connexions (`application_name`, `client_addr`), fermer les sessions `idle` orphelines, ajuster le pool |
| 7 | Alertes répétitives et perte de supervision | Regrouper les alertes d'un même incident (un blocage déclenche les 3 alertes) et passer de la relance manuelle dans pgAdmin à un outil durable (par ex. Prometheus avec `postgres_exporter` et Grafana) qui garde l'historique et notifie une équipe | Équipe d'exploitation | Disponibilité de la collecte (dernière mesure reçue), nombre d'alertes par incident | Alerte si aucune mesure depuis plus de 1 min | Une erreur de connexion de la supervision est traitée comme un incident (`pg_isready`, puis connexion réelle). Une procédure écrite décrit le traitement de chaque alerte |

## 16. Questions de compréhension

1. **Pourquoi utiliser un compte de supervision dédié ?**
   Pour appliquer le moindre privilège. `nova_monitor` voit l'activité et les statistiques de toute l'instance grâce à `pg_monitor`, mais il ne lit pas les tables métier (`permission denied for schema ventes`), ne modifie rien et ne peut pas interrompre de session. Si son mot de passe fuit, le risque est limité. Ses connexions sont aussi faciles à repérer dans les journaux et dans `pg_stat_activity`, et ses droits se retirent sans toucher aux comptes d'administration ou applicatifs.

2. **Quelle différence entre `idle` et `idle in transaction` ?**
   `idle` : la session attend une commande et n'a **aucune transaction ouverte**, elle ne retient rien. `idle in transaction` : elle n'exécute rien non plus, mais une transaction a été ouverte (`BEGIN`) sans être terminée. Elle **conserve ses verrous** (la session A pendant l'incident) et empêche VACUUM de nettoyer les versions mortes plus récentes que son instantané.

3. **Une session `active` consomme-t-elle nécessairement du processeur ?**
   Non. `active` signifie seulement qu'une requête est en cours. Elle peut être en train d'attendre : `PgSleep` à l'étape 7, `Lock / transactionid` pour B à l'étape 8, ou encore des entrées/sorties ou le client. Il faut regarder `wait_event_type` et `wait_event` : une valeur vide indique un vrai travail CPU.

4. **Comment identifier la session qui bloque une autre session ?**
   Avec `pg_blocking_pids(pid)` sur la session bloquée, dans `pg_stat_activity` : ici, `pg_blocking_pids(924) = {915}`. On retrouve ensuite le PID bloquant dans `pg_stat_activity` (état, `application_name`, utilisateur, `xact_start`). `pg_locks` permet de vérifier le détail : verrou demandé non accordé (`granted = f`) face au verrou détenu.

5. **Pourquoi la session B attend-elle alors que son `UPDATE` est simple ?**
   Sa durée ne dépend pas de sa complexité mais de l'accès à la ligne. A a déjà modifié la ligne `Clavier` dans une transaction non terminée. PostgreSQL ne peut pas laisser B écrire sur une version de la ligne dont le sort (validée ou annulée) n'est pas encore connu. B attend donc la fin de la transaction de A (`ShareLock` sur le `transactionid` de A).

6. **Pourquoi faut-il annuler les transactions A et B pour conserver le stock initial ?**
   Chacune ajoute 1. Le `ROLLBACK` de A annule son +1 et libère le verrou. B termine alors son `UPDATE` **sur la valeur d'origine** (40, donc 41). Si B validait, le stock passerait à 41 : il faut donc aussi annuler B. Après les deux `ROLLBACK`, le stock est bien à 40.

7. **Quelle différence entre `lock_timeout` et `statement_timeout` ?**
   `lock_timeout` ne limite que le **temps d'attente d'un verrou** : B a été annulée au bout de 5 s d'attente exactement. `statement_timeout` limite la **durée totale** de la commande, qu'elle travaille ou qu'elle attende. Le premier vise précisément les blocages, le second les requêtes trop longues en général. Dans les deux cas, c'est la commande qui est annulée, pas la session.

8. **Une annulation de requête ferme-t-elle automatiquement la session ?**
   Non. `pg_cancel_backend` (ou un timeout de commande) annule seulement la requête en cours. La session reste connectée et, dans un bloc `BEGIN`, la transaction passe en erreur (`current transaction is aborted`, observé à l'étape 11) et **garde ses verrous** jusqu'au `ROLLBACK`. Seul `pg_terminate_backend` (ou `idle_in_transaction_session_timeout`) ferme la session et annule sa transaction.

9. **Pourquoi plusieurs alertes peuvent-elles correspondre au même incident ?**
   Les indicateurs mesurent les conséquences d'un même problème de plusieurs façons. Le blocage du TP a déclenché « sessions bloquées » (B), puis « requête active > 10 s » (B qui attend), puis « transaction inactive > 30 s » (A, la cause). Il faut regrouper ces alertes et chercher leur origine commune, au lieu de traiter chaque alerte à part.

10. **Pourquoi faut-il surveiller aussi les sauvegardes et l'espace libre ?**
    Ces deux problèmes ne se voient pas dans `pg_stat_activity` et ne donnent aucun signe tant qu'il n'est pas trop tard. Un disque plein arrête les écritures (WAL) et peut arrêter l'instance. Une sauvegarde ancienne ou jamais testée ne se remarque qu'au moment d'en avoir besoin (TP3). Ici, la partition hôte n'a plus que 12 % d'espace libre et le dernier dump date de 3 jours : les deux indicateurs seraient en alerte, alors que l'activité SQL est normale.

## 17. État en fin de TP

Captures : `tp5_29_etat_final_stock_40.jpg`, `tp5_24`, `tp5_25`.

- Stock du Clavier : **40**, identique à la valeur de départ.
- Aucune transaction `idle in transaction`, aucune session bloquée.
- Paramètres de session remis à zéro dans A et B (`RESET lock_timeout`, `statement_timeout`, `idle_in_transaction_session_timeout`).
- Le rôle `nova_monitor` et le serveur pgAdmin « Nova — Supervision » sont conservés pour la suite. Le mot de passe est dans `.env`, qui n'est pas versionné. pgAdmin le garde dans son propre stockage, qui n'est pas livré.
- Pour arrêter l'environnement : `docker compose stop`.
