# TP7 : Accorder un accès temporaire à un prestataire

## Objectif

Le but de ce TP est d'ouvrir un accès temporaire à Léa Martin, une prestataire externe chargée d'examiner les statistiques des tables du schéma `ventes`. Elle doit pouvoir consulter des informations techniques, sans lire les données clients ni modifier les tables métier. L'accès doit être nominatif, limité, borné dans le temps, observé, puis clôturé proprement à la fin de l'intervention.

Fichiers du TP :
- `sql/07_acces_prestataire.sql` : création du schéma, de la vue, du rôle de permissions et du compte, puis activation pour 10 minutes, sans mot de passe ;
- `sql/07_revocation.sql` : procédure de révocation et vérifications ;
- `sql/07_suppression_compte.sql` : contrôle des dépendances et suppression définitive du compte ;
- `captures/` : captures de pgAdmin (`.jpg`) et des terminaux (`.png`) ;
- `preuves/01_journaux_prestataire.txt` : extrait des journaux PostgreSQL concernant le compte du prestataire.

J'ai travaillé avec trois postes, comme demandé dans le sujet :

| Poste | Outil | Utilisation |
|---|---|---|
| ADMIN | Query Tool de pgAdmin avec `nova_admin`, et un terminal `psql` pour le mot de passe | création, observation et révocation |
| PRESTATAIRE A | terminal `psql` avec `presta_lea_martin` | session conservée ouverte |
| PRESTATAIRE B | terminal `psql` avec `presta_lea_martin` | tests de nouvelles connexions |

Le sujet utilise `docker compose -f compose.yml`. Dans mon projet, le fichier s'appelle `compose.yaml`, qui est un nom reconnu par défaut, donc j'ai retiré l'option `-f`. Les heures indiquées sont en UTC, comme sur le serveur.

Les étapes 1 à 3 du sujet présentent le contexte, les objectifs et l'organisation en trois terminaux. Elles ne demandent aucune manipulation, c'est pourquoi le compte rendu commence à l'étape 4.

## Étape 4 : demande d'habilitation

J'ai rempli la fiche avant de créer quoi que ce soit.

| Champ | Valeur |
|---|---|
| Référence | DEM-TP11-001 |
| Prestataire | Léa Martin |
| Compte demandé | `presta_lea_martin` |
| Responsable interne | Administrateur Nova Services |
| Motif | Diagnostic des statistiques des tables de vente |
| Base concernée | `nova_services` |
| Accès autorisé | Lecture de la vue de diagnostic |
| Accès interdit | Lecture des données clients et modification des tables métier |
| Durée du laboratoire | 10 minutes, puis échéance raccourcie pour le test |
| Fin d'intervention | Désactivation, fermeture des sessions et retrait du rôle |

Matrice des permissions :

| Action | Autorisation |
|---|---|
| Se connecter à `nova_services` | Oui |
| Consulter la vue de diagnostic | Oui |
| Lire directement `ventes.clients` | Non |
| Modifier `ventes.produits` | Non |
| Créer une table dans le schéma de diagnostic | Non |
| Administrer les rôles | Non |

Cette matrice ne couvre que les objets du TP. Dans une vraie revue des habilitations, il faudrait aussi regarder ce qui est accordé à `PUBLIC`, puisque tous les rôles en héritent. C'est pour cela que j'ai retiré les droits de `PUBLIC` sur le schéma et la vue de diagnostic.

## Étape 5 : contexte administrateur

Dans pgAdmin, je suis connecté à `nova_services` avec `nova_admin`, qui est superutilisateur. C'est le compte d'administration du conteneur : il peut créer des rôles, régler leur journalisation et terminer leurs sessions.

![Contexte de la session administrateur](captures/tp7_01_contexte_admin.jpg)

Le schéma `ventes` contient les quatre tables des TP précédents : `clients`, `commandes`, `lignes_commande` et `produits`.

![Tables du schéma ventes](captures/tp7_02_tables_ventes.jpg)

Le Query Tool de pgAdmin fonctionne en autocommit par défaut. Je n'ai mis aucun `BEGIN` autour du TP, pour que chaque changement de droits soit validé tout de suite et visible par les sessions du prestataire.

## Étape 6 : vue de diagnostic limitée

J'ai créé un schéma dédié, appartenant à `nova_admin`, et j'ai retiré tous les droits de `PUBLIC` dessus. Dans ce schéma, la vue `etat_tables` ne reprend que quelques colonnes de `pg_stat_user_tables`, filtrées sur le schéma `ventes`.

```sql
CREATE SCHEMA diagnostic_prestataire
    AUTHORIZATION nova_admin;

REVOKE ALL ON SCHEMA diagnostic_prestataire FROM PUBLIC;

CREATE VIEW diagnostic_prestataire.etat_tables AS
SELECT
    schemaname,
    relname AS table_nom,
    n_live_tup AS lignes_estimees,
    n_dead_tup AS lignes_mortes_estimees,
    last_analyze,
    last_autoanalyze,
    last_vacuum,
    last_autovacuum
FROM pg_catalog.pg_stat_user_tables
WHERE schemaname = 'ventes';

REVOKE ALL
    ON diagnostic_prestataire.etat_tables
    FROM PUBLIC;
```

![Création du schéma et de la vue](captures/tp7_03_schema_vue_creation.jpg)

Le script est plus long que l'éditeur, donc la capture n'en montre que le début. Le message `REVOKE` correspond à la dernière instruction, le retrait des droits de `PUBLIC` sur la vue : tout le script s'est exécuté sans erreur. Les droits obtenus sont vérifiés plus bas, à l'étape 7.

En lisant la vue en administrateur, j'obtiens une ligne par table du schéma `ventes`. On y voit le nom de la table, une estimation du nombre de lignes vivantes et mortes, et les dates de maintenance. Aucune donnée client n'y apparaît : pas de nom, d'adresse ni d'e-mail.

![Lecture de la vue de diagnostic en administrateur](captures/tp7_04_vue_diagnostic_admin.jpg)

| Table | Lignes estimées | Lignes mortes estimées |
|---|---|---|
| `lignes_commande` | 7 | 3 |
| `clients` | 6 | 5 |
| `produits` | 5 | 11 |
| `commandes` | 5 | 4 |

Ces compteurs sont des estimations statistiques, pas un `COUNT(*)` exact. Les colonnes `last_analyze`, `last_vacuum` et leurs versions automatiques sont vides : la base est très peu utilisée, donc ni `ANALYZE` ni `VACUUM` n'ont été lancés depuis la dernière remise à zéro des statistiques. Ce n'est pas un problème de droits.

La vue s'exécute avec les droits de son propriétaire, `nova_admin`. Le prestataire n'aura donc besoin que du droit `SELECT` sur la vue, sans aucun droit sur les tables métier.

## Étape 7 : rôle de permissions et compte nominatif

Le rôle `nova_diagnostic_temp` ne peut pas se connecter. Il sert seulement à regrouper les trois droits nécessaires : se connecter à la base, entrer dans le schéma de diagnostic et lire la vue.

```sql
CREATE ROLE nova_diagnostic_temp NOLOGIN;

GRANT CONNECT
    ON DATABASE nova_services
    TO nova_diagnostic_temp;

GRANT USAGE
    ON SCHEMA diagnostic_prestataire
    TO nova_diagnostic_temp;

GRANT SELECT
    ON diagnostic_prestataire.etat_tables
    TO nova_diagnostic_temp;
```

Je n'ai pas accordé `pg_monitor`, car ce rôle donne accès à beaucoup de vues de statistiques de toute l'instance. Pour cette mission, la vue limitée suffit.

Le compte `presta_lea_martin` est créé désactivé (`NOLOGIN`), sans aucun droit d'administration, et limité à deux connexions simultanées. Il reçoit ensuite le rôle de diagnostic.

```sql
CREATE ROLE presta_lea_martin
    WITH
    NOLOGIN
    INHERIT
    NOSUPERUSER
    NOCREATEDB
    NOCREATEROLE
    NOREPLICATION
    NOBYPASSRLS
    CONNECTION LIMIT 2;

GRANT nova_diagnostic_temp TO presta_lea_martin;
```

![Création des rôles](captures/tp7_05_roles_creation.jpg)

Là aussi, la fin du script est hors de l'éditeur. Le message `GRANT ROLE` correspond à la dernière instruction, l'attribution du rôle de diagnostic au compte.

![Vérification des deux rôles](captures/tp7_06_roles_verification.jpg)

| Rôle | `rolcanlogin` | `rolconnlimit` | Membre de | Fonction |
|---|---|---|---|---|
| `nova_diagnostic_temp` | false | -1 | aucun | regroupe les permissions |
| `presta_lea_martin` | false | 2 | `nova_diagnostic_temp` | identifie la personne qui se connecte |

J'ai aussi relu les listes de droits (ACL) de la base, du schéma et de la vue. Ces droits n'ont pas changé pendant le TP, puisque la révocation porte sur le compte et pas sur le rôle de diagnostic.

```sql
SELECT 'base' AS objet, datname AS nom, datacl::text AS droits
FROM pg_database
WHERE datname = 'nova_services'
UNION ALL
SELECT 'schema', nspname, nspacl::text
FROM pg_namespace
WHERE nspname = 'diagnostic_prestataire'
UNION ALL
SELECT 'vue', relname, relacl::text
FROM pg_class
WHERE oid = 'diagnostic_prestataire.etat_tables'::regclass;
```

![Droits sur la base, le schéma et la vue](captures/tp7_05b_droits_objets_diagnostic.jpg)

| Objet | Droit de `nova_diagnostic_temp` | Signification |
|---|---|---|
| base `nova_services` | `c` | `CONNECT` |
| schéma `diagnostic_prestataire` | `U` | `USAGE`, sans `C` (`CREATE`) |
| vue `etat_tables` | `r` | `SELECT` seulement |

Aucune entrée ne commence par `=`, ce qui serait la notation de `PUBLIC`. Les retraits de droits de l'étape 6 ont donc bien fonctionné : seuls `nova_admin` et le rôle de diagnostic ont accès au schéma et à la vue.

Le mot de passe n'apparaît dans aucun script. Je l'ai défini dans un terminal `psql` administrateur, avec la commande `\password`, qui demande la saisie deux fois sans l'afficher et envoie au serveur une empreinte déjà calculée :

```bash
docker compose exec postgres psql -X -U nova_admin -d nova_services
```

```sql
\set AUTOCOMMIT on
SET password_encryption = 'scram-sha-256';
\password presta_lea_martin
```

Pour vérifier, j'ai seulement affiché si un mot de passe existe et le début de son empreinte, qui indique la méthode utilisée.

![Mot de passe défini en SCRAM-SHA-256](captures/tp7_07_admin_mot_de_passe.png)

Le mot de passe est bien enregistré au format `SCRAM-SHA-256`.

## Étape 8 : traçabilité et activation

J'ai d'abord activé la journalisation de toutes les instructions SQL, mais seulement pour ce compte. Le réglage s'applique à chaque nouvelle session de `presta_lea_martin`. Ensuite, j'ai activé le compte pour 10 minutes. Le bloc `DO` calcule l'échéance avec l'horloge du serveur, car `ALTER ROLE ... VALID UNTIL` n'accepte qu'une valeur fixe, pas une expression.

```sql
ALTER ROLE presta_lea_martin
    SET log_statement = 'all';

DO $$
BEGIN
    EXECUTE format(
        'ALTER ROLE presta_lea_martin LOGIN VALID UNTIL %L',
        clock_timestamp() + interval '10 minutes'
    );
END
$$;
```

Vérification après l'activation :

| Indicateur | Valeur |
|---|---|
| `rolcanlogin` | true |
| `rolconnlimit` | 2 |
| `rolvaliduntil` | 10:23:26 |
| Heure du serveur | 10:13:34 |
| `rolconfig` | `{log_statement=all}` |

L'échéance se situe bien environ 10 minutes après l'heure du serveur.

L'historique des requêtes de pgAdmin garde la trace de cette exécution, avec son heure (11:13:26 en heure locale, soit 10:13:26 UTC) et son résultat. On y voit aussi toute la suite du TP, jusqu'au `DROP ROLE`.

![Activation du compte dans l'historique de pgAdmin](captures/tp7_06b_activation_10_minutes.jpg)

Ces journaux peuvent contenir le texte des requêtes, donc parfois des données sensibles. Leur consultation et leur conservation doivent être maîtrisées. Ce réglage de laboratoire ne remplace pas un vrai système d'audit protégé contre la modification.

## Étape 9 : contrôle réel du mot de passe

Dans le terminal PRESTATAIRE B, j'ai lancé une connexion TCP avec `-h postgres`, en tapant volontairement un mauvais mot de passe.

```bash
docker compose exec postgres psql -X -h postgres -U presta_lea_martin -d nova_services -W
```

![Mauvais mot de passe refusé](captures/tp7_08_mauvais_mot_de_passe.png)

La connexion est refusée avec `password authentication failed for user "presta_lea_martin"`.

L'option `-W` force seulement psql à demander un mot de passe. Elle ne prouve pas que le serveur le vérifie : avec une règle `trust`, n'importe quel mot de passe serait accepté. C'est pour cela que le test avec un mauvais mot de passe est indispensable. Le journal du serveur indique la règle de `pg_hba.conf` qui a été appliquée :

```
FATAL:  password authentication failed for user "presta_lea_martin"
DETAIL:  Connection matched file "/var/lib/postgresql/data/pg_hba.conf" line 128: "host all all all scram-sha-256"
```

Dans ce conteneur, les règles `trust` ne concernent que le socket local et les adresses `127.0.0.1` et `::1`. Une connexion TCP vers `postgres` passe par l'adresse du réseau Docker et tombe sur la règle `scram-sha-256`. Je n'ai donc pas eu besoin du dépannage de l'étape 17.

## Étape 10 : tests de permissions avant l'expiration

Dans le terminal PRESTATAIRE A, je me suis connecté avec le bon mot de passe. J'ai nommé la session, puis j'ai vérifié mon identité et lu la vue.

```sql
SET application_name = 'tp11_prestataire_a';

SELECT session_user, current_user, current_database(), pg_backend_pid(), clock_timestamp();

SELECT * FROM diagnostic_prestataire.etat_tables;
```

![Connexion du prestataire et lecture de la vue](captures/tp7_09_prestataire_connexion_vue.png)

La session est authentifiée en `presta_lea_martin`, sur `nova_services`, avec le PID 4053. La lecture de la vue fonctionne et donne les mêmes chiffres que côté administrateur.

`application_name` aide à repérer la session, mais le client peut y mettre ce qu'il veut. Il ne remplace donc pas l'identité authentifiée, qui est `session_user`.

J'ai ensuite lancé les trois tests interdits, séparément et sans `BEGIN` :

```sql
SELECT * FROM ventes.clients LIMIT 1;
UPDATE ventes.produits SET stock = stock WHERE false;
CREATE TABLE diagnostic_prestataire.test_intervention (id integer);
```

![Tests interdits refusés](captures/tp7_10_prestataire_refus.png)

| Test | Résultat |
|---|---|
| Lecture de `ventes.clients` | `permission denied for schema ventes` |
| Modification de `ventes.produits` | `permission denied for schema ventes` |
| Création d'une table dans `diagnostic_prestataire` | `permission denied for schema diagnostic_prestataire` |

Les refus arrivent dès le schéma : le prestataire n'a même pas `USAGE` sur `ventes`, donc il ne peut atteindre aucune table de ce schéma. Pour la création de table, il a `USAGE` sur `diagnostic_prestataire` mais pas `CREATE`.

Le `WHERE false` de l'`UPDATE` garantit qu'aucune ligne ne serait modifiée si un droit avait été donné par erreur. PostgreSQL vérifie quand même les droits avant d'exécuter l'instruction, donc le test reste valable.

## Étape 11 : observation de la session et des journaux

Depuis pgAdmin, j'ai retrouvé la session A dans `pg_stat_activity`.

```sql
SELECT
    pid,
    usename,
    application_name,
    client_addr,
    backend_start::timestamptz(0) AS backend_start,
    state,
    left(query, 60) AS derniere_requete
FROM pg_stat_activity
WHERE usename = 'presta_lea_martin';
```

![Session du prestataire dans pg_stat_activity](captures/tp7_11_pg_stat_activity.jpg)

| Élément relevé | Valeur |
|---|---|
| Compte authentifié | `presta_lea_martin` |
| PID | 4053 |
| `application_name` | `tp11_prestataire_a` |
| Adresse cliente | 172.23.0.2 (réseau Docker) |
| Heure de connexion | 10:15:50 |
| État | `idle` |
| Dernière requête | le `CREATE TABLE` refusé |

`pg_stat_activity` ne montre que les sessions présentes au moment de la requête. Ce n'est pas un historique : une fois la session fermée, elle disparaît de la vue. L'historique durable, ce sont les journaux.

J'ai donc consulté les journaux du conteneur et gardé uniquement les lignes du prestataire dans `preuves/01_journaux_prestataire.txt`.

```bash
docker compose logs --since=10m postgres
```

Le format par défaut des lignes affiche l'heure et le PID, mais pas le nom du compte. J'ai donc filtré sur les PID des sessions du prestataire. Toutes ses instructions apparaissent, y compris celles qui ont été refusées :

```
10:16:58.663 UTC [4053] LOG:  statement: SET application_name = 'tp11_prestataire_a';
10:17:12.770 UTC [4053] LOG:  statement: SELECT * FROM diagnostic_prestataire.etat_tables;
10:18:20.187 UTC [4053] LOG:  statement: SELECT * FROM ventes.clients LIMIT 1;
10:18:20.187 UTC [4053] ERROR:  permission denied for schema ventes at character 15
```

Aucun mot de passe ne figure dans ces journaux. `\password` envoie seulement une empreinte, et les instructions de `nova_admin` ne sont pas journalisées, car le réglage `log_statement = 'all'` ne concerne que le compte du prestataire.

## Étape 12 : expiration du mot de passe

Pour accélérer le test, j'ai ramené l'échéance à 2 minutes.

```sql
DO $$
BEGIN
    EXECUTE format(
        'ALTER ROLE presta_lea_martin VALID UNTIL %L',
        clock_timestamp() + interval '2 minutes'
    );
END
$$;
```

![Réduction de l'échéance à 2 minutes dans l'historique de pgAdmin](captures/tp7_11b_reduction_2_minutes.jpg)

Puis j'ai suivi le temps restant avec l'horloge du serveur :

```sql
SELECT
    rolname,
    rolcanlogin,
    rolvaliduntil::timestamptz(0) AS rolvaliduntil,
    clock_timestamp()::timestamptz(0) AS heure_serveur,
    date_trunc('second', rolvaliduntil - clock_timestamp()) AS temps_restant,
    rolvaliduntil < clock_timestamp() AS mot_de_passe_expire
FROM pg_roles
WHERE rolname = 'presta_lea_martin';
```

![Il reste 1 minute 33 secondes](captures/tp7_12_validite_2_minutes.jpg)

À 10:23:24, l'échéance de 10:23:13 était dépassée : `mot_de_passe_expire = true`. Le compte reste en `LOGIN` : `VALID UNTIL` ne touche que la validité du mot de passe.

![Mot de passe expiré](captures/tp7_13_mot_de_passe_expire.jpg)

J'ai ensuite tenté une nouvelle connexion dans PRESTATAIRE B, avec le bon mot de passe cette fois :

![Nouvelle connexion refusée après expiration](captures/tp7_14_nouvelle_connexion_expiree.png)

La connexion est refusée avec le même message générique qu'un mauvais mot de passe. Le client ne sait pas pourquoi, ce qui évite de donner des indices à un attaquant. Le journal du serveur, lui, donne la vraie raison :

```
FATAL:  password authentication failed for user "presta_lea_martin"
DETAIL:  User "presta_lea_martin" has an expired password.
```

Il restait à tester la session déjà ouverte. J'avais fermé la session A par erreur avant ce test. Comme le mot de passe était expiré, je ne pouvais plus la rouvrir. J'ai donc redonné 5 minutes de validité au compte depuis le terminal administrateur, rouvert la session A (PID 5541), puis fait expirer le mot de passe immédiatement :

```sql
ALTER ROLE presta_lea_martin
    VALID UNTIL '-infinity';
```

`-infinity` est une date toujours dépassée, donc le mot de passe est expiré tout de suite. Au même moment, `pg_stat_activity` montre que la session A est toujours là.

![Mot de passe expiré, session A encore ouverte](captures/tp7_15a_expiration_session_ouverte.jpg)

Dans la session A, les requêtes fonctionnent toujours après l'expiration (10:32:20) :

![Session existante toujours active après expiration](captures/tp7_15_session_existante_active.png)

L'expiration n'est vérifiée qu'au moment de l'authentification. Une session déjà authentifiée n'est jamais revérifiée, donc elle continue de fonctionner.

## Étape 13 : désactivation, puis fermeture des sessions

J'ai d'abord bloqué les nouvelles connexions :

```sql
ALTER ROLE presta_lea_martin
    NOLOGIN
    PASSWORD NULL;
```

Cette commande interdit les nouvelles connexions et supprime l'empreinte du mot de passe. Pour la vérification, j'ai joint `pg_authid` pour savoir si le mot de passe est vide, et `pg_stat_activity` pour voir les sessions.

![Compte désactivé et mot de passe supprimé](captures/tp7_16_nologin_password_null.jpg)

`rolcanlogin` vaut `false` et `mot_de_passe_supprime` vaut `true`, mais la session 5541 est toujours ouverte. Dans le terminal A, une requête fonctionne encore à 10:34:38 :

![Session toujours active après NOLOGIN](captures/tp7_17_session_apres_nologin.png)

`NOLOGIN` ne ferme pas les connexions existantes, il empêche seulement d'en ouvrir de nouvelles.

Il faut donc fermer la session explicitement. Je n'ai terminé que les sessions de ce compte, en excluant la mienne par précaution. Le second argument de `pg_terminate_backend` fait attendre jusqu'à 5 secondes la fin réelle de la session, au lieu de seulement envoyer le signal.

```sql
SELECT
    pid,
    usename,
    application_name,
    pg_terminate_backend(pid, 5000) AS session_coupee
FROM pg_stat_activity
WHERE usename = 'presta_lea_martin'
  AND pid <> pg_backend_pid();
```

![Session du prestataire terminée](captures/tp7_18_terminate_backend.jpg)

La session 5541 a été coupée (`session_coupee = true`). Elle n'avait pas de transaction ouverte, mais si elle en avait eu une, celle-ci aurait été annulée. Dans le terminal A, la requête suivante signale la perte de connexion, et la tentative de reconnexion automatique de psql échoue :

![Session A coupée](captures/tp7_20_session_coupee.png)

Côté serveur, on retrouve la coupure, puis la tentative de reconnexion refusée :

```
10:35:21.879 UTC [5541] FATAL:  terminating connection due to administrator command
10:36:45.390 UTC [6156] FATAL:  password authentication failed for user "presta_lea_martin"
10:36:45.390 UTC [6156] DETAIL:  User "presta_lea_martin" has no password assigned.
```

## Étape 14 : retrait des permissions et vérification

```sql
REVOKE nova_diagnostic_temp FROM presta_lea_martin;

SELECT
    rolname,
    rolcanlogin,
    pg_has_role('presta_lea_martin', 'nova_diagnostic_temp', 'MEMBER') AS membre_diagnostic,
    has_table_privilege('presta_lea_martin', 'diagnostic_prestataire.etat_tables', 'SELECT') AS peut_lire_vue,
    (SELECT count(*) FROM pg_stat_activity WHERE usename = 'presta_lea_martin') AS sessions_restantes
FROM pg_roles
WHERE rolname = 'presta_lea_martin';
```

![Vérification après révocation](captures/tp7_19_revocation_verification.jpg)

| Indicateur | Valeur |
|---|---|
| `rolcanlogin` | false |
| `membre_diagnostic` | false |
| `peut_lire_vue` | false |
| `sessions_restantes` | 0 |

Retirer l'appartenance ne suffit pas à prouver que le compte n'a plus accès. Il pourrait encore avoir des droits accordés directement ou hérités d'un autre rôle. C'est pour cela que j'ai aussi vérifié le droit effectif sur la vue avec `has_table_privilege`.

Une dernière connexion depuis PRESTATAIRE B est refusée :

![Connexion refusée après la clôture](captures/tp7_21_connexion_refusee_finale.png)

Dans le journal, la raison est `User "presta_lea_martin" has no password assigned`. Le contrôle du mot de passe échoue avant même la vérification de `NOLOGIN`. Le compte est donc bloqué deux fois.

## Étape 15 : fiche de fin d'intervention

| Contrôle | Résultat / preuve |
|---|---|
| Référence de la demande | DEM-TP11-001 |
| Compte concerné | `presta_lea_martin` |
| Heure de clôture | 10:35 UTC (retrait du rôle), compte supprimé à 10:39 UTC |
| Nouvelles connexions interdites | `rolcanlogin = false` (`tp7_16`, `tp7_19`) |
| Mot de passe retiré | `PASSWORD NULL` exécuté, `mot_de_passe_supprime = true` (`tp7_16`) |
| Sessions restantes | 0 (`tp7_19`) |
| Appartenance au rôle de diagnostic | retirée, `membre_diagnostic = false` (`tp7_19`) |
| Lecture de la vue | refusée, `has_table_privilege = false` (`tp7_19`) |
| Test de nouvelle connexion | refusé (`tp7_21`) |
| Traces conservées | `preuves/01_journaux_prestataire.txt`, captures `tp7_08` à `tp7_21` |
| Administrateur responsable | `nova_admin`, administrateur Nova Services |

L'accès a été clôturé par plusieurs contrôles complémentaires, pas seulement par l'échéance du mot de passe. Les tests ont montré que l'expiration seule laisse la session ouverte fonctionner, et que `NOLOGIN` seul ne coupe pas non plus la session existante. Il a fallu enchaîner la désactivation, la fermeture des sessions et le retrait des droits, puis vérifier chaque point.

## Étape 16 : suppression définitive du compte (option)

Avant de supprimer le compte, j'ai vérifié qu'il ne restait rien qui en dépende : objets possédés, droits accordés directement, appartenances et sessions. Les rôles existent au niveau du cluster, donc j'ai utilisé `pg_shdepend`, qui couvre toutes les bases.

![Contrôle des dépendances avant suppression](captures/tp7_22_dependances_avant_suppression.jpg)

Les quatre compteurs sont à 0. Les éléments de traçabilité sont déjà conservés (journaux et captures), donc j'ai pu supprimer le compte sans `DROP OWNED` ni `CASCADE` :

```sql
DROP ROLE presta_lea_martin;
```

![Compte supprimé, rôle de diagnostic conservé](captures/tp7_23_drop_role.jpg)

Le réglage `log_statement` propre au compte a été supprimé avec lui. J'ai conservé le rôle `nova_diagnostic_temp`, le schéma `diagnostic_prestataire` et la vue, pour pouvoir les réutiliser lors d'une future intervention avec un nouveau compte nominatif.

## Étape 17 : dépannage

Je n'ai pas eu besoin de modifier `pg_hba.conf`. Le mauvais mot de passe a été refusé dès l'étape 9, et le journal montre que la connexion TCP du prestataire correspond à la règle `host all all all scram-sha-256`.

## Résultats des tests

| Test | Résultat attendu | Résultat obtenu | Preuve |
|---|---|---|---|
| Mauvais mot de passe avant expiration | Refus | Refus | `tp7_08` |
| Bon mot de passe avant expiration | Connexion réussie | Connexion réussie, PID 4053 | `tp7_09` |
| Lecture de la vue | Autorisée | Autorisée, 4 lignes | `tp7_09` |
| Lecture directe des clients | Refusée | `permission denied for schema ventes` | `tp7_10` |
| Modification des produits | Refusée | `permission denied for schema ventes` | `tp7_10` |
| Création d'une table | Refusée | `permission denied for schema diagnostic_prestataire` | `tp7_10` |
| Nouvelle connexion après expiration | Refusée | Refusée (`expired password` dans le journal) | `tp7_14` |
| Session existante après expiration | Toujours utilisable | Utilisable | `tp7_15` |
| Session existante après `NOLOGIN` | Toujours utilisable | Utilisable | `tp7_17` |
| Session après terminaison du backend | Fermée | Connexion perdue, reconnexion refusée | `tp7_18`, `tp7_20` |
| Lecture de la vue après retrait du rôle | Droit effectif absent | `has_table_privilege = false` | `tp7_19` |
| Nouvelle connexion après clôture | Refusée | Refusée | `tp7_21` |

## Procédure de révocation

L'ordre compte : on ferme d'abord la porte, ensuite on fait sortir ceux qui sont dedans, puis on retire les droits et on vérifie.

1. Désactiver le compte et supprimer son mot de passe : `ALTER ROLE presta_lea_martin NOLOGIN PASSWORD NULL;`.
2. Lister les sessions du compte dans `pg_stat_activity`.
3. Les terminer avec `pg_terminate_backend(pid, 5000)`, en filtrant sur le compte et en excluant sa propre session.
4. Retirer le rôle de permissions : `REVOKE nova_diagnostic_temp FROM presta_lea_martin;`.
5. Vérifier `rolcanlogin = false`, l'appartenance, le droit effectif sur la vue et `sessions_restantes = 0`.
6. Tenter une nouvelle connexion pour confirmer le refus.
7. Conserver les journaux et les captures, puis remplir la fiche de fin d'intervention.
8. En option, contrôler les dépendances et supprimer le compte avec `DROP ROLE`.

Le script correspondant est `sql/07_revocation.sql`, et la suppression est dans `sql/07_suppression_compte.sql`.

## Questions de compréhension

1. Pourquoi un compte nominatif : chaque action est rattachée à une personne précise, dans les journaux comme dans `pg_stat_activity`. Avec un compte partagé, on ne saurait pas qui a fait quoi, et on ne pourrait pas couper l'accès d'une seule personne sans gêner les autres.
2. Pourquoi séparer le compte et le rôle de permissions : les droits sont définis une seule fois dans `nova_diagnostic_temp` et réutilisables pour un autre prestataire. Pour clôturer, il suffit de retirer l'appartenance, sans chercher chaque droit un par un. Le compte, lui, ne sert qu'à identifier la personne.
3. Pourquoi une vue plutôt que les tables clients : la vue ne montre que des informations techniques (noms de tables, estimations, dates de maintenance). Le prestataire n'a aucun droit sur `ventes`, donc il ne peut pas voir les données personnelles des clients, même par erreur. C'est le principe du moindre privilège.
4. Ce que contrôle `VALID UNTIL` : uniquement la date après laquelle le mot de passe n'est plus accepté pour une nouvelle authentification. Il ne désactive pas le rôle, ne ferme pas les sessions ouvertes et ne s'applique pas aux méthodes d'authentification sans mot de passe, comme `trust` ou `peer`.
5. Pourquoi `-W` ne prouve rien : cette option oblige seulement psql à demander un mot de passe avant de se connecter. Si `pg_hba.conf` applique une règle `trust`, le serveur accepte la connexion sans regarder ce qui a été tapé. Seul le refus d'un mauvais mot de passe prouve la vérification.
6. Pourquoi une session reste ouverte après expiration : le mot de passe n'est vérifié qu'une seule fois, au moment de la connexion. Ensuite, la session est déjà authentifiée et PostgreSQL ne la revérifie pas. C'est ce que montre la capture `tp7_15`.
7. Différence entre `NOLOGIN`, `REVOKE` et `pg_terminate_backend()` : `NOLOGIN` empêche les nouvelles connexions, `REVOKE` retire des droits, et `pg_terminate_backend()` ferme une session existante. Aucun des trois ne fait le travail des deux autres. Il faut donc les combiner.
8. Pourquoi bloquer les nouvelles connexions avant de fermer les sessions : sinon le prestataire, ou un outil qui se reconnecte automatiquement, pourrait rouvrir une session juste après la coupure. On l'a vu avec psql, qui a tenté une reconnexion automatique, refusée parce que le compte était déjà désactivé.
9. Pourquoi une échéance ne remplace pas une procédure de départ : l'échéance laisse les sessions ouvertes, ne retire aucun droit et ne laisse aucune preuve de clôture. Si l'intervention se termine plus tôt, il faut aussi pouvoir couper l'accès tout de suite. La procédure garantit un état final vérifié.
10. Ce qu'il faut vérifier avant `DROP ROLE` : les objets possédés par le compte, les droits encore accordés directement, les dépendances dans toutes les bases du cluster, les appartenances qui permettraient à d'autres de l'utiliser, et la conservation des traces. Il ne faut pas lancer `DROP OWNED ... CASCADE` sans regarder, car cela peut supprimer des objets.

## Difficultés rencontrées

J'ai fermé la session A par erreur avant de tester l'étape 12.2. Comme le mot de passe avait déjà expiré, je ne pouvais plus la rouvrir. J'ai redonné 5 minutes de validité au compte depuis le terminal administrateur, rouvert la session, puis fait expirer le mot de passe immédiatement avec `VALID UNTIL '-infinity'`. Cette erreur m'a fait comprendre qu'une échéance n'est jamais définitive : un administrateur peut la repousser à tout moment, ce qui est une raison de plus pour finir par `NOLOGIN`, le retrait des droits et une vérification.

L'onglet Query Tool de pgAdmin est devenu vide deux fois pendant le TP, juste après l'activation du compte et après la réduction de l'échéance. Les résultats de ces deux requêtes ne sont donc pas sur une capture. J'ai vérifié en ligne de commande que les commandes avaient bien été appliquées (c'est de là que vient le tableau de l'étape 8), puis j'ai ouvert un nouvel onglet Query Tool sur `nova_services` pour continuer. Pour garder une preuve de ces exécutions, j'ai utilisé l'onglet Query History de pgAdmin, qui conserve chaque requête avec son heure et son résultat (`tp7_06b` et `tp7_11b`).

Pour retrouver les actions du prestataire dans les journaux, je n'ai pas pu filtrer sur le nom du compte, car le format par défaut des lignes ne l'affiche pas. J'ai filtré sur les PID relevés dans `pg_stat_activity` et dans les messages d'erreur. Pour un vrai suivi, il faudrait ajouter `%u` (utilisateur) et `%a` (application) dans `log_line_prefix`.

Le message côté client est identique pour un mauvais mot de passe, un mot de passe expiré ou un mot de passe supprimé. Il m'a fallu lire le journal du serveur (`DETAIL`) pour savoir quelle protection avait réellement bloqué chaque connexion.

## État en fin de TP

Le compte `presta_lea_martin` n'existe plus, et aucune session ne reste ouverte. Le rôle `nova_diagnostic_temp`, le schéma `diagnostic_prestataire` et la vue `etat_tables` sont conservés pour une prochaine intervention. Le fichier `pg_hba.conf` n'a pas été modifié.
