# TP5 : Superviser PostgreSQL et traiter un incident

## Objectif

Le but de ce TP est de surveiller l'activité de l'instance avec un compte dédié, de créer un petit tableau d'alertes, puis de provoquer un blocage entre deux sessions pour le détecter, trouver sa cause et le résoudre. À la fin, j'ai rédigé une fiche d'incident et un plan d'actions préventif.

Fichiers du TP :
- `sql/05_supervision.sql` : création du compte de supervision, sans mot de passe ;
- `sql/05_tableau_alertes.sql` : requête du tableau d'alertes ;
- `captures/` : captures de pgAdmin ;
- `preuves/` : sorties des commandes terminal (`pg_isready`, `df`, `docker stats`, journaux).

J'ai utilisé quatre onglets Query Tool dans pgAdmin : un onglet administrateur, les sessions A et B avec le compte de l'application `nova_app`, et la session C avec le compte de supervision. Les heures indiquées sont en UTC, comme sur le serveur.

## Étape 1 : vérifier l'environnement

Je suis connecté à `nova_services` avec `nova_admin`, en PostgreSQL 17.12.

![Vérification de l'environnement](captures/tp5_01_environnement.jpg)

Le produit utilisé pour la simulation est le clavier (id 1), avec un stock de 40. L'application a bien le droit de modifier le stock.

![Produit de référence](captures/tp5_02_produit_reference.jpg)

## Étape 2 : compte de supervision

J'ai créé le rôle `nova_monitor`, qui peut se connecter mais n'a aucun droit d'administration. Il est membre du rôle prédéfini `pg_monitor`, qui permet de lire les vues de statistiques.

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

Le mot de passe a été défini à part et n'est pas dans le script. J'ai ensuite créé le serveur « Nova - Supervision » dans pgAdmin.

![Vérification du compte de supervision](captures/tp5_03_compte_supervision.jpg)

| Vérification | Résultat |
|---|---|
| Attributs | seulement `LOGIN`, aucun droit d'administration |
| Appartenance | `pg_monitor` |
| `CONNECT` sur `nova_services` | oui |
| `SELECT` sur `ventes.produits` | non |

Ce compte peut observer l'instance mais pas lire les données métier. Depuis la session C, `SELECT count(*) FROM ventes.produits` renvoie `permission denied for schema ventes`.

![Le compte de supervision ne lit pas les données métier](captures/tp5_07_supervision_sans_acces_metier.jpg)

## Étapes 3 et 4 : sessions de travail

| Session | Compte | `application_name` | PID |
|---|---|---|---|
| A | `nova_app` | `tp5_session_a` | 915 |
| B | `nova_app` | `tp5_session_b` | 924 |
| C | `nova_monitor` | `tp5_supervision` | 897 |

Chaque session commence par `SET application_name`, ce qui permet de la reconnaître dans `pg_stat_activity`. Dans A et B, j'ai aussi mis un `statement_timeout` de 5 minutes et un `idle_in_transaction_session_timeout` de 10 minutes, comme demandé dans le sujet. Chaque onglet a sa propre connexion, donc son propre PID.

![Session A](captures/tp5_04_session_A.jpg)

![Session B](captures/tp5_05_session_B.jpg)

![Session C de supervision](captures/tp5_06_session_C_supervision.jpg)

![Sessions au départ](captures/tp5_08_sessions_initiales.jpg)

Au départ, A et B sont `idle` : elles attendent une commande. La seule session `active` est C, celle qui fait l'observation.

## Étape 5 : disponibilité

J'ai testé la disponibilité du serveur avec `pg_isready` (`preuves/01_disponibilite_pg_isready.txt`) :

```
$ docker compose exec -T postgres pg_isready -h 127.0.0.1 -U nova_monitor -d nova_services
127.0.0.1:5432 - accepting connections
```

`pg_isready` indique seulement que le serveur accepte les connexions. Il ne vérifie pas le mot de passe ni les droits. La vraie connexion de `nova_monitor` dans pgAdmin, visible sur la capture de la session C, prouve que l'authentification fonctionne. Une base disponible n'est pas forcément performante : elle peut accepter les connexions et répondre lentement. C'est pour ça qu'il faut aussi surveiller les requêtes longues et les blocages.

## Étape 6 : tableau d'alertes

La requête `sql/05_tableau_alertes.sql` calcule trois indicateurs sur les sessions de la base, sans compter la session qui observe.

| Indicateur | Condition |
|---|---|
| Requêtes actives > 10 secondes | session `active` depuis plus de 10 s |
| Sessions bloquées | `pg_blocking_pids(pid)` non vide |
| Transactions inactives > 30 secondes | `idle in transaction` depuis plus de 30 s |

Sans incident, les trois indicateurs sont à OK.

![Tableau d'alertes au départ](captures/tp5_09_tableau_alertes_initial.jpg)

## Étape 7 : détecter une requête longue

Dans la session A, j'ai lancé `SELECT pg_sleep(60);`. pgAdmin affiche que la requête est en cours.

![Requête longue en cours dans A](captures/tp5_10_requete_longue_A_en_cours.jpg)

| Heure | Observation depuis C |
|---|---|
| 10:38:48 | A est `active`, attente `Timeout / PgSleep`, depuis 12 s |
| 10:39:02 | le tableau passe en alerte sur les requêtes longues |
| 10:39:37 | la requête de A se termine après 1 min |
| 10:39:50 | les trois indicateurs sont de nouveau à OK |

![Activité de la session A](captures/tp5_11_requete_longue_activite.jpg)

![Alerte requête longue](captures/tp5_12_requete_longue_alerte.jpg)

![Fin de la requête longue](captures/tp5_13_requete_longue_terminee.jpg)

Après la fin de la requête, le tableau revient à OK.

![Retour à OK](captures/tp5_14_requete_longue_retour_ok.jpg)

Cette requête longue ne montre pas un problème d'index ni une surcharge du processeur. La session attend volontairement et ne lit aucune table. Avant de conclure sur une requête longue, il faut regarder ce qu'elle attend, puis son plan d'exécution comme au TP4.

## Étape 8 : créer un blocage

Dans la session A, à 10:40:10, j'ai ouvert une transaction et modifié le stock du clavier, sans la terminer :

```sql
BEGIN;

UPDATE ventes.produits
SET stock = stock + 1
WHERE nom = 'Clavier';
```

Le stock passe à 41 dans A, et la transaction reste ouverte.

![Modification dans A sans fin de transaction](captures/tp5_15_blocage_A_update.jpg)

Dans la session B, la même commande reste en attente et pgAdmin affiche « Waiting for the query to complete ».

![Session B en attente](captures/tp5_16_blocage_B_en_attente.jpg)

A garde un verrou sur la ligne du clavier jusqu'à la fin de sa transaction. B veut modifier la même ligne, donc elle doit attendre que A valide ou annule.

## Étape 9 : identifier le responsable

Depuis C, à 10:41:07 :

| pid | application_name | state | attente | sessions bloquantes |
|---|---|---|---|---|
| 915 | tp5_session_a | idle in transaction | Client / ClientRead | aucune |
| 924 | tp5_session_b | active | Lock / transactionid | 915 |

![Identification du blocage](captures/tp5_18_blocage_identification.jpg)

B est `active`, mais elle attend un verrou. `pg_blocking_pids` montre que c'est la session 915, donc A, qui la bloque. A n'exécute rien mais garde sa transaction ouverte.

La vue `pg_locks` donne le détail :

| pid | Session | Type de verrou | Mode | Accordé | Transaction |
|---|---|---|---|---|---|
| 915 | A | transactionid | ExclusiveLock | oui | 903 |
| 924 | B | transactionid | ExclusiveLock | oui | 904 |
| 924 | B | tuple | ExclusiveLock | oui | - |
| 924 | B | transactionid | ShareLock | non | 903 |

![Verrous dans pg_locks](captures/tp5_20_blocage_pg_locks.jpg)

B a obtenu le verrou sur la ligne, mais elle demande un verrou sur la transaction 903, celle de A. Ce verrou n'est pas accordé : B attend la fin de la transaction de A.

Le tableau d'alertes a évolué pendant l'incident :

| Heure | Requêtes > 10 s | Sessions bloquées | Transactions inactives > 30 s |
|---|---|---|---|
| 10:39:50 | OK | OK | OK |
| 10:40:27 | ALERTE | ALERTE | OK |
| 10:41:11 | ALERTE | ALERTE | ALERTE |
| 10:41:54 | OK | OK | OK |

À 10:40:27, deux alertes sont levées. La transaction de A n'est pas encore inactive depuis 30 secondes.

![Deux alertes](captures/tp5_17_blocage_deux_alertes.jpg)

À 10:41:11, les trois alertes sont levées.

![Les trois alertes](captures/tp5_19_blocage_trois_alertes.jpg)

Un seul incident a déclenché les trois alertes. Ce n'est pas un deadlock : B attend A, mais A n'attend pas B. Dans le cas d'un deadlock, PostgreSQL l'aurait détecté et aurait annulé une des deux transactions.

## Étape 10 : résoudre le blocage

À 10:41:30, j'ai fait `ROLLBACK` dans A. Le verrou a été libéré.

![ROLLBACK dans A](captures/tp5_21_resolution_rollback_A.jpg)

L'`UPDATE` de B s'est terminé tout de suite, après 1 min 16 s d'attente. B a modifié la valeur d'origine, donc le stock affiché est 41.

![Session B débloquée](captures/tp5_22_resolution_B_debloquee.jpg)

J'ai ensuite fait `ROLLBACK` dans B, et le stock est revenu à 40.

![Stock revenu à 40](captures/tp5_23_resolution_rollback_B_stock_40.jpg)

Depuis C, A et B sont de nouveau `idle` et plus aucune session n'est bloquée.

![Sessions revenues à idle](captures/tp5_24_resolution_sessions_idle.jpg)

Le tableau est revenu à OK.

![Tableau revenu à OK](captures/tp5_25_resolution_alertes_ok.jpg)

## Étape 11 : limiter l'attente avec lock_timeout

J'ai recréé le même blocage depuis A. Dans B, j'ai cette fois fixé une limite d'attente :

```sql
SET lock_timeout = '5s';

BEGIN;

UPDATE ventes.produits
SET stock = stock + 1
WHERE nom = 'Clavier';
```

Au bout de 5 secondes, la commande est annulée avec l'erreur `canceling statement due to lock timeout`.

![Erreur lock_timeout](captures/tp5_26_lock_timeout_erreur.jpg)

La transaction de B est alors en erreur : toute nouvelle commande renvoie `current transaction is aborted, commands ignored until end of transaction block` jusqu'au `ROLLBACK`.

![Transaction de B en erreur](captures/tp5_27_lock_timeout_transaction_avortee.jpg)

J'ai fait `ROLLBACK` dans les deux sessions puis remis les paramètres à zéro avec `RESET lock_timeout`, `RESET statement_timeout` et `RESET idle_in_transaction_session_timeout`.

![ROLLBACK et RESET](captures/tp5_28_lock_timeout_rollback_reset.jpg)

Le stock est de nouveau à 40.

![Stock final à 40](captures/tp5_29_etat_final_stock_40.jpg)

| Paramètre | Ce qu'il limite | Quand la limite est atteinte |
|---|---|---|
| `lock_timeout` | l'attente d'un verrou | la commande est annulée |
| `statement_timeout` | la durée totale d'une commande | la commande est annulée |
| `idle_in_transaction_session_timeout` | l'inactivité dans une transaction ouverte | la session est fermée |

Le timeout ne règle pas le problème de fond. Il évite à B d'attendre trop longtemps, mais A garde son verrou.

## Annuler une requête ou fermer une session

`pg_cancel_backend(pid)` annule la requête en cours mais laisse la session connectée. Si elle était dans une transaction, ses verrous restent posés jusqu'au `ROLLBACK`. Cette fonction ne sert à rien sur une session `idle in transaction`, qui n'a pas de requête en cours.

`pg_terminate_backend(pid)` ferme la session et annule sa transaction. Ici je n'en ai pas eu besoin, car je pouvais faire `ROLLBACK` dans chaque session. Si A n'avait plus répondu, c'était la seule solution, après avoir vérifié le PID et l'impact pour les utilisateurs. Le compte `nova_monitor` n'a volontairement pas le droit de fermer des sessions.

## Étape 12 : taille et maintenance

La base occupe 63 MB, surtout à cause de la table `atelier_perf.commandes` du TP4.

![Taille de la base](captures/tp5_30_taille_base.jpg)

![Maintenance des tables](captures/tp5_31_maintenance_tables.jpg)

La table `ventes.produits` a 10 anciennes versions de lignes, qui viennent des `UPDATE` du TP. Même annulée, une modification laisse une ancienne version que VACUUM nettoiera. Les tables de `ventes` n'ont jamais eu d'autovacuum : elles sont trop petites pour atteindre le seuil de déclenchement.

D'après `df -h`, la partition du serveur n'a plus que 12 % d'espace libre (`preuves/02_disque_conteneurs_sauvegarde.txt`) :

```
$ docker compose exec postgres df -h /var/lib/postgresql/data
/dev/nvme0n1p4  413G  341G   51G  88% /var/lib/postgresql/data

$ docker stats --no-stream
nova-services-db-pgadmin-1    0.03%   242.7MiB / 30.13GiB   0.79%
nova-services-db-postgres-1   0.00%   42.68MiB / 30.13GiB   0.14%
```
 Le seuil de 20 % est dépassé. La base n'en est pas la cause, mais elle partage ce disque avec le reste de la machine. La dernière sauvegarde date du TP3, il y a plusieurs jours. Avec une sauvegarde quotidienne, cet indicateur serait aussi en alerte.

## Étape 13 : journaux

Dans les journaux de PostgreSQL (`preuves/03_journaux_postgres.txt`), on retrouve :
- l'erreur `permission denied for schema ventes` du test de `nova_monitor` ;
- l'erreur `canceling statement due to lock timeout` de la session B, avec son PID ;
- l'erreur `current transaction is aborted` qui a suivi ;
- des checkpoints normaux.

Il n'y a aucune erreur d'authentification. En revanche, l'attente de B à l'étape 8 n'apparaît pas, car l'option `log_lock_waits` est désactivée par défaut. Je ne l'ai vue que grâce à `pg_stat_activity`.

## Étape 14 : fiche d'incident

| Élément | Réponse |
|---|---|
| Symptôme | la modification du stock du clavier par l'application reste en attente, sans erreur |
| Détection | tableau d'alertes : sessions bloquées et requête longue, puis transaction inactive |
| Heure de détection | 10:40:27 |
| Session affectée | PID 924, session B, en attente d'un verrou |
| Session responsable | PID 915, session A, `idle in transaction` depuis 10:40:10 |
| Cause | A a modifié la ligne du clavier et a laissé sa transaction ouverte, en gardant le verrou |
| Action | `ROLLBACK` dans A, puis `ROLLBACK` dans B pour revenir à l'état initial |
| Heure de résolution | 10:41:30 |
| Durée | 1 min 16 s d'attente pour B |
| Vérification | plus de session bloquée, tableau à OK, stock à 40 |
| Prévention | transactions courtes, `lock_timeout` et `idle_in_transaction_session_timeout` pour l'application |
| Captures | avant : `tp5_18`, `tp5_19`, `tp5_20` ; après : `tp5_23`, `tp5_24`, `tp5_25` |

Le symptôme, c'est la session B qui ne se termine pas. En regardant seulement B, on pourrait penser à une requête lente. La cause est en fait dans une autre session qui ne fait rien : A garde un verrou. Annuler B ne règle rien tant que A reste ouverte. C'est `pg_blocking_pids` qui m'a permis de remonter jusqu'à la cause.

## Étape 15 : plan d'actions préventif

| Risque | Action | Responsable | Indicateur et seuil | Réaction |
|---|---|---|---|---|
| Transaction laissée ouverte | toujours terminer les transactions dans le code, `idle_in_transaction_session_timeout` à 60 s pour `nova_app` | développeurs et DBA | transaction inactive depuis plus de 30 s | trouver le PID, contacter le responsable, `pg_terminate_backend` si la session ne répond plus |
| Attente sur un verrou | `lock_timeout` pour l'application, avec une nouvelle tentative dans le code | développeurs et DBA | au moins une session bloquée | remonter à la session bloquante, activer `log_lock_waits` |
| Requête trop longue | analyser le plan avec `EXPLAIN (ANALYZE, BUFFERS)`, `statement_timeout` en sécurité | DBA | requête active depuis plus de 10 s | regarder l'attente, puis le plan ; annuler seulement si nécessaire |
| Disque plein | suivre l'espace libre et la taille de la base | administrateur système | moins de 20 % libre | libérer de la place ou déplacer les données sur un volume dédié |
| Sauvegarde trop ancienne | automatiser le `pg_dump` du TP3 et tester la restauration chaque mois | administrateur système | dernière sauvegarde de plus de 26 h | relancer la sauvegarde et chercher la cause de l'échec |
| Trop de connexions | limiter les connexions de `nova_app` et utiliser un pool | DBA et développeurs | plus de 80 % de `max_connections` | trouver l'application responsable et fermer les sessions inutiles |
| Supervision manuelle | passer à un outil comme Prometheus et Grafana, qui garde l'historique et envoie les alertes, sans utiliser d'identifiant de client ou de commande comme label pour ne pas créer trop de séries | exploitation | aucune mesure reçue depuis 1 min | traiter la perte de supervision comme un incident |

## Questions de compréhension

1. Pourquoi un compte de supervision dédié : il voit l'activité de l'instance mais ne peut ni lire les données métier ni rien modifier. Si son mot de passe fuit, le risque est limité.
2. Différence entre `idle` et `idle in transaction` : une session `idle` attend une commande sans transaction ouverte. Une session `idle in transaction` n'exécute rien mais a une transaction ouverte, donc elle garde ses verrous.
3. Une session `active` consomme-t-elle forcément du processeur ? Non. Elle peut attendre, comme avec `pg_sleep` ou un verrou. Il faut regarder les colonnes `wait_event_type` et `wait_event`.
4. Comment trouver la session qui en bloque une autre : avec `pg_blocking_pids(pid)` sur la session bloquée. Ici, `pg_blocking_pids(924)` renvoyait 915.
5. Pourquoi B attend alors que son `UPDATE` est simple : A a déjà modifié la même ligne sans terminer sa transaction. B doit attendre de savoir si A valide ou annule.
6. Pourquoi annuler A et B : chacune ajoute 1 au stock. Après le `ROLLBACK` de A, B termine sa modification. Il faut aussi annuler B pour revenir à 40.
7. Différence entre `lock_timeout` et `statement_timeout` : `lock_timeout` limite seulement l'attente d'un verrou, `statement_timeout` limite la durée totale de la commande.
8. Une annulation de requête ferme-t-elle la session ? Non. La session reste connectée et la transaction reste en erreur jusqu'au `ROLLBACK`. Seul `pg_terminate_backend` ferme la session.
9. Pourquoi plusieurs alertes pour un seul incident : le même blocage a déclenché la requête longue et la session bloquée pour B, et la transaction inactive pour A. Il faut chercher la cause commune.
10. Pourquoi surveiller les sauvegardes et l'espace libre : ces problèmes ne se voient pas dans `pg_stat_activity`. Un disque plein peut arrêter la base, et une sauvegarde trop vieille ne se remarque qu'au moment d'en avoir besoin.

## Difficultés rencontrées

Dans `pg_stat_activity`, la colonne `query` de la session A ne montrait pas l'`UPDATE` responsable du blocage, mais une requête interne lancée par pgAdmin après chaque exécution. J'ai donc identifié A grâce à son état et à `pg_blocking_pids`, et pas grâce au texte de la requête.

pgAdmin n'a pas d'équivalent à la commande `\watch` de psql. J'ai relancé le tableau d'alertes à la main à chaque étape, en ajoutant une colonne avec l'heure pour pouvoir comparer les résultats.

## État en fin de TP

Le stock du clavier est de 40, comme au départ. Il n'y a plus de transaction ouverte ni de session bloquée, et les paramètres des sessions A et B ont été remis à zéro. Le compte `nova_monitor` et le serveur « Nova - Supervision » sont conservés.
