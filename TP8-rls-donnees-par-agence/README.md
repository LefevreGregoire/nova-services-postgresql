# TP8 : Une base commune, des données séparées par agence

## Objectif

Le but de ce TP est de séparer les clients de trois agences, Bordeaux, Lyon et Paris, qui utilisent la même base et la même table. Un `GRANT SELECT` autorise la lecture de toute la table, sans distinguer les lignes. J'ai donc mis en place la Row-Level Security (RLS), la sécurité au niveau des lignes : chaque commercial ne peut lire, ajouter et modifier que les clients de son agence, quelle que soit la requête qu'il écrit.

Fichiers du TP :
- `sql/08_structure_donnees.sql` : création du schéma, des trois tables et des données fictives ;
- `sql/08_roles_permissions.sql` : rôle commun, comptes des commerciaux, affectations et permissions classiques, sans mot de passe ;
- `sql/08_politiques_rls.sql` : activation de la RLS et création des quatre politiques ;
- `captures/` : captures de pgAdmin (`.jpg`) et des terminaux (`.png`) ;
- `preuves/01_politiques_rls.txt` : conditions complètes des quatre politiques ;
- `preuves/02_refus_journal.txt` : refus enregistrés dans le journal de PostgreSQL.

J'ai travaillé avec deux postes, comme demandé dans le sujet :

| Poste | Outil | Utilisation |
|---|---|---|
| ADMIN | Query Tool de pgAdmin avec `nova_admin`, et un terminal `psql` pour les mots de passe | création des objets, des rôles et des politiques, vérifications |
| COMMERCIAL | terminal `psql` avec `rls_alice_bordeaux`, `rls_bob_lyon` et `rls_chloe_paris` | tests de lecture et d'écriture |

Le sujet utilise `docker compose -f compose.yml`. Dans mon projet, le fichier s'appelle `compose.yaml`, qui est un nom reconnu par défaut, donc j'ai retiré l'option `-f`. Les heures du journal sont en UTC, comme sur le serveur.

Les étapes 1 à 3 du sujet présentent le contexte, les objectifs et l'organisation. Elles ne demandent aucune manipulation, c'est pourquoi le compte rendu commence à l'étape 4.

## Matrice d'accès par agence

Ce tableau résume les accès que les permissions et les politiques doivent garantir.

| Compte | Agence | Clients de Bordeaux | Clients de Lyon | Clients de Paris |
|---|---|---|---|---|
| `rls_alice_bordeaux` | Bordeaux | lecture, ajout, modification | aucun accès | aucun accès |
| `rls_bob_lyon` | Lyon | aucun accès | lecture, ajout, modification | aucun accès |
| `rls_chloe_paris` | Paris | aucun accès | aucun accès | lecture, ajout, modification |
| `nova_admin` | toutes | accès complet | accès complet | accès complet |

Les commerciaux peuvent aussi lire la liste des agences et leur propre affectation. Ils ne peuvent ni supprimer un client, ni transférer un client vers une autre agence, ni changer d'agence, ni créer d'objet dans le schéma.

## Étape 4 : préparer les tables

Je suis connecté à `nova_services` avec `nova_admin`. Le schéma `atelier_rls` n'existait pas encore, et les tables du schéma `ventes` ne sont pas utilisées dans ce TP.

![Connexion administrateur](captures/tp8_01_connexion_admin.jpg)

Le Query Tool de pgAdmin fonctionne en autocommit par défaut, donc chaque modification est visible tout de suite par les autres sessions. C'est l'équivalent du `\set AUTOCOMMIT on` du sujet.

J'ai créé le schéma, retiré les droits de `PUBLIC`, puis créé la table des agences.

![Création du schéma et des agences](captures/tp8_02_schema_agences.jpg)

La table `clients` contient une colonne `agence_id`. C'est sur elle que toute la séparation va reposer. Elle est `NOT NULL` et liée à `agences` par une clé étrangère : un client a forcément une agence, et cette agence existe.

![Création de la table des clients](captures/tp8_03_table_clients.jpg)

La table `affectations` associe chaque compte PostgreSQL à une agence. Comme `utilisateur` est la clé primaire, un compte ne peut avoir qu'une seule agence.

![Création de la table des affectations](captures/tp8_04_table_affectations.jpg)

Les six clients fictifs sont bien là, deux par agence :

![Six clients, deux par agence](captures/tp8_05_six_clients.jpg)

## Étape 5 : comptes des commerciaux

Le rôle `rls_commercial` ne peut pas se connecter (`NOLOGIN`). Il porte les permissions communes. Les trois comptes nominatifs peuvent se connecter et n'ont aucun droit d'administration. L'attribut `NOBYPASSRLS` est important ici : un compte `BYPASSRLS` ignorerait toutes les politiques.

```sql
CREATE ROLE rls_commercial NOLOGIN;

CREATE ROLE rls_alice_bordeaux
    WITH LOGIN INHERIT
    NOSUPERUSER NOCREATEDB NOCREATEROLE
    NOREPLICATION NOBYPASSRLS;
```

![Création du rôle commun et des trois comptes](captures/tp8_06_creation_roles.jpg)

J'ai ensuite rattaché les trois comptes au rôle commun et ajouté leurs affectations.

![Rattachement au rôle commun et affectations](captures/tp8_07_affectations.jpg)

| Compte | Agence | `agence_id` |
|---|---|---|
| `rls_alice_bordeaux` | Bordeaux | 1 |
| `rls_bob_lyon` | Lyon | 2 |
| `rls_chloe_paris` | Paris | 3 |

J'ai défini les mots de passe dans un terminal `psql` avec `\password`, qui les demande deux fois sans les afficher. Ils n'apparaissent donc dans aucun script. Pour vérifier, j'ai seulement affiché le début de l'empreinte, qui indique la méthode utilisée.

![Mots de passe définis en SCRAM-SHA-256](captures/tp8_11_mots_de_passe.png)

Les trois comptes ont un mot de passe au format `SCRAM-SHA-256`. `rls_commercial` n'en a pas, ce qui est normal puisqu'il ne se connecte pas.

## Étape 6 : permissions classiques

J'ai d'abord retiré les droits de `PUBLIC` sur les tables et les séquences, puis donné au rôle commun uniquement ce qui est nécessaire.

![Permissions classiques accordées au rôle commun](captures/tp8_08_permissions.jpg)

| Objet | Droit accordé | Utilité |
|---|---|---|
| base `nova_services` | `CONNECT` | se connecter |
| schéma `atelier_rls` | `USAGE` | accéder aux objets du schéma |
| `agences` | `SELECT` | lire la liste des agences, commune à tous |
| `affectations` | `SELECT` | permettre aux politiques de retrouver l'agence du compte |
| `clients` | `SELECT`, `INSERT`, `UPDATE` | travailler sur les clients |
| séquence `clients_id_seq` | `USAGE` | obtenir un nouvel `id` pendant une insertion |

Pour contrôler le résultat, j'ai affiché les droits effectifs d'Alice avec `has_table_privilege`, qui tient compte des droits hérités du rôle commun.

![Droits effectifs d'Alice](captures/tp8_09_droits_effectifs.jpg)

Alice ne peut que lire `agences` et `affectations`. Sur `clients`, elle peut lire, ajouter et modifier, mais pas supprimer. Elle ne peut rien créer dans le schéma.

## Étape 7 : protéger la table des affectations

Les politiques sur les clients vont lire la table `affectations` avec les droits du commercial connecté. Il lui faut donc un droit de lecture dessus, mais sans voir les affectations des autres. J'ai activé une première RLS sur cette table.

```sql
ALTER TABLE atelier_rls.affectations
    ENABLE ROW LEVEL SECURITY;

CREATE POLICY affectation_personnelle
    ON atelier_rls.affectations
    FOR SELECT
    TO rls_commercial
    USING (
        utilisateur = current_user
    );
```

![RLS sur la table des affectations](captures/tp8_10_rls_affectations.jpg)

`current_user` est le rôle PostgreSQL effectif de la session. Chaque commercial ne voit donc que sa propre ligne.

## Étape 8 : limites d'un simple GRANT SELECT

Dans le terminal COMMERCIAL, je me suis connecté avec le compte d'Alice :

```bash
docker compose exec postgres psql -X -h postgres -U rls_alice_bordeaux -d nova_services -W
```

Avec `-h postgres`, la connexion passe par le réseau et le mot de passe est vraiment vérifié, comme je l'avais constaté dans le TP7.

![Alice voit les six clients avant la RLS](captures/tp8_12_alice_avant_rls.png)

`session_user` et `current_user` valent tous les deux `rls_alice_bordeaux`. Alice ne voit que son affectation, à l'agence 1. Par contre, elle voit les six clients, y compris ceux de Lyon et de Paris. La RLS de la table `affectations` ne protège que cette table. Sur `clients`, il n'y a encore qu'un `GRANT SELECT`, qui porte sur la table entière.

## Étape 9 : activer la RLS sur les clients

Dans le poste ADMIN, j'ai activé la RLS sur `clients`, sans créer de politique.

![Activation de la RLS sur les clients](captures/tp8_13_rls_clients_activee.jpg)

J'ai relancé une lecture dans la session d'Alice, restée ouverte depuis l'étape 8 :

![Aucune ligne visible sans politique](captures/tp8_14_alice_rls_sans_politique.png)

Alice ne voit plus aucune ligne, et il n'y a pas d'erreur. Elle a toujours le droit `SELECT`, donc sa requête est acceptée, mais aucune politique ne lui ouvre de lignes. Quand la RLS est activée sans politique, tout est refusé par défaut. Le changement s'est appliqué tout de suite, sans qu'Alice ait besoin de se reconnecter.

## Étape 10 : politiques de lecture et d'écriture

J'ai créé une politique par type d'opération. Les trois utilisent la même condition : il doit exister une affectation qui relie le compte connecté à l'agence du client.

La première concerne la lecture. Une ligne est visible si son agence est celle du compte connecté.

```sql
CREATE POLICY clients_lecture_agence
    ON atelier_rls.clients
    FOR SELECT
    TO rls_commercial
    USING (
        EXISTS (
            SELECT 1
            FROM atelier_rls.affectations AS a
            WHERE a.utilisateur = current_user
              AND a.agence_id = clients.agence_id
        )
    );
```

![Politique de lecture](captures/tp8_15_politique_select.jpg)

La deuxième concerne l'insertion. Le nouveau client doit appartenir à l'agence du commercial. Il n'y a pas de `USING`, car il n'existe pas encore de ligne à cibler.

![Politique d'insertion](captures/tp8_16_politique_insert.jpg)

La troisième concerne la modification. Elle a les deux clauses : `USING` pour la ligne avant la modification, et `WITH CHECK` pour la ligne après.

![Politique de modification](captures/tp8_17_politique_update.jpg)

## Différence entre USING et WITH CHECK

| Clause | Ligne contrôlée | Question posée | Si la condition est fausse |
|---|---|---|---|
| `USING` | la ligne existante | le compte peut-il la voir ou la cibler ? | la ligne est ignorée, sans erreur |
| `WITH CHECK` | la nouvelle ligne, ou la ligne après modification | ce nouvel état est-il autorisé ? | la commande échoue avec une erreur |

`USING` agit comme un filtre ajouté à la requête. Pour le commercial, une ligne filtrée n'existe pas, d'où un résultat vide ou un `UPDATE 0`. `WITH CHECK` agit au moment d'écrire : PostgreSQL ne peut pas ignorer une ligne que le commercial demande explicitement d'enregistrer, donc il refuse la commande.

Un `SELECT` n'utilise que `USING`, un `INSERT` n'utilise que `WITH CHECK`, et un `UPDATE` a besoin des deux. Le transfert d'un client à l'étape 13 montre bien pourquoi.

## Étape 11 : séparation des lectures

Alice ne voit plus que les deux clients de Bordeaux :

![Lecture avec Alice](captures/tp8_18_alice_lecture.png)

La même capture montre deux essais pour contourner la règle. Avec `WHERE agence_id = 2`, elle obtient zéro ligne, sans erreur. Avec `WHERE true`, elle obtient seulement Bordeaux. La condition de la politique s'ajoute à celle de la requête, donc aucun filtre écrit par Alice ne peut élargir son accès.

Bob ne voit que les deux clients de Lyon :

![Lecture avec Bob](captures/tp8_19_bob_lecture.png)

Chloé ne voit que les deux clients de Paris :

![Lecture avec Chloé](captures/tp8_20_chloe_lecture.png)

Les trois comptes ont exécuté exactement la même requête, avec les mêmes permissions classiques. Seule leur affectation change le résultat.

## Étape 12 : insertions

Je me suis reconnecté avec Alice et j'ai lancé les tests sans `BEGIN`, pour qu'une erreur ne bloque pas les commandes suivantes.

![Insertion autorisée à Bordeaux, refusée à Lyon](captures/tp8_21_alice_insertions.png)

L'insertion à Bordeaux réussit : le nouveau client reçoit l'`id` 7, et Alice voit maintenant trois clients. L'insertion à Lyon est refusée avec `new row violates row-level security policy for table "clients"`. Alice a pourtant le droit `INSERT` sur la table. C'est `WITH CHECK` qui refuse une ligne dont l'agence n'est pas la sienne.

Une insertion refusée consomme quand même un numéro de la séquence. À la fin du TP, `clients_id_seq` est à 9 alors que le dernier client a l'`id` 7 : les numéros 8 et 9 correspondent aux deux insertions refusées, celle-ci et celle du bonus. Un trou dans les identifiants ne veut donc pas dire qu'un client a été créé ou supprimé.

## Étape 13 : modifications et transferts

![Modifications avec Alice](captures/tp8_22_alice_modifications.png)

| Test | Résultat | Explication |
|---|---|---|
| Modifier l'e-mail d'un client de Bordeaux | `UPDATE 1` | la ligne est visible et reste à Bordeaux |
| Modifier les clients de Lyon | `UPDATE 0` | `USING` les écarte, il n'y a rien à modifier |
| Transférer un client de Bordeaux vers Lyon | erreur RLS | la ligne est visible, mais `WITH CHECK` refuse le nouvel état |

Pour le transfert, `USING` laisse Alice cibler le client, puisqu'il est à Bordeaux au départ. Après la modification, il appartiendrait à Lyon, et `WITH CHECK` refuse. La dernière requête de la capture confirme que rien n'a changé : le client est toujours à l'agence 1, avec l'e-mail modifié par le premier test.

## Étape 14 : changer sa propre agence

![Modification de l'affectation refusée](captures/tp8_23_alice_affectation.png)

Cette fois, le message est `permission denied for table affectations`. Ce n'est pas un refus de la RLS mais des permissions classiques : Alice n'a que `SELECT` sur cette table. Son agence est toujours la 1.

Si chaque commercial pouvait modifier librement cette table, la protection ne servirait plus à rien. Il suffirait à Alice de remplacer son agence par 2 pour voir tous les clients de Lyon, avec des politiques qui fonctionneraient pourtant normalement. La sécurité des clients dépend donc directement de celle de la table `affectations`.

Les refus des étapes 12 à 16 sont aussi dans le journal de PostgreSQL (`preuves/02_refus_journal.txt`).

## Étape 15 : comptes privilégiés

Avec `nova_admin`, la même requête renvoie les sept clients, toutes agences confondues :

![Tous les clients visibles par l'administrateur](captures/tp8_24_admin_tous_clients.jpg)

Les attributs des comptes expliquent cette différence :

![Attributs des comptes](captures/tp8_25_attributs_comptes.jpg)

![Propriétaire des tables et état de la RLS](captures/tp8_26_proprietaire_rls.jpg)

`nova_admin` contourne la RLS pour trois raisons : il est superutilisateur, il a l'attribut `BYPASSRLS`, et il est propriétaire des deux tables. Les trois commerciaux n'ont aucun de ces privilèges.

La colonne `rls_forcee` vaut `false`. Avec `FORCE ROW LEVEL SECURITY`, un propriétaire ordinaire serait soumis lui aussi aux politiques. Pour `nova_admin`, cela ne changerait rien, car cette option ne s'applique ni aux superutilisateurs ni aux comptes `BYPASSRLS`. C'est pour cela que les tests doivent être faits avec les comptes des commerciaux.

## Étape 16 : retirer l'affectation d'un commercial (bonus)

J'ai supprimé l'affectation d'Alice depuis le poste ADMIN.

![Retrait de l'affectation d'Alice](captures/tp8_27_retrait_affectation.jpg)

Dans sa session toujours ouverte, Alice ne voit plus aucun client, et même une insertion à Bordeaux est refusée :

![Alice sans affectation](captures/tp8_28_alice_sans_affectation.png)

Sans affectation, la sous-requête `EXISTS` ne trouve rien, donc la condition est fausse pour toutes les lignes. Un oubli dans la table `affectations` bloque l'accès au lieu de l'ouvrir, ce qui est le comportement le plus sûr.

J'ai ensuite rétabli l'affectation :

![Affectation rétablie](captures/tp8_29_affectation_retablie.jpg)

Alice retrouve ses trois clients dès la requête suivante, sans se reconnecter :

![Alice retrouve ses clients](captures/tp8_30_alice_affectation_retablie.png)

## Étape 17 : contrôle des politiques et limites

La vue `pg_policies` montre les quatre politiques prévues : une sur `affectations` et trois sur `clients`.

![Liste des politiques](captures/tp8_31_politiques.jpg)

| Table | Politique | Commande | `USING` | `WITH CHECK` |
|---|---|---|---|---|
| `affectations` | `affectation_personnelle` | `SELECT` | oui | non |
| `clients` | `clients_lecture_agence` | `SELECT` | oui | non |
| `clients` | `clients_insertion_agence` | `INSERT` | non | oui |
| `clients` | `clients_modification_agence` | `UPDATE` | oui | oui |

pgAdmin coupe les conditions trop longues. Leur texte complet est dans `preuves/01_politiques_rls.txt`.

La RLS a aussi des limites :
- les données des agences restent dans la même table. La séparation est logique, pas physique ;
- un administrateur peut modifier ou désactiver les politiques, donc elle ne protège pas contre lui ;
- elle ne s'applique pas aux opérations globales comme `TRUNCATE`. Il faut donc continuer à limiter les permissions classiques, et ici les commerciaux n'ont pas ce droit ;
- plusieurs politiques permissives se combinent avec `OR`. Une seule politique trop large, par exemple `USING (true)`, suffirait à rouvrir l'accès à toutes les agences ;
- `current_user` n'identifie le commercial que si chacun a son propre compte PostgreSQL.

## Étape 18 : dépannage

Je n'ai pas eu besoin du tableau de dépannage du sujet. Les erreurs obtenues pendant les tests étaient toutes attendues, et les tests lancés sans `BEGIN` n'ont jamais laissé de transaction en erreur.

## Résultats des tests

| Test avec Alice | Résultat attendu | Résultat obtenu | Preuve |
|---|---|---|---|
| Lire les clients de Bordeaux | Autorisé | 2 lignes | `tp8_18` |
| Lire les clients de Lyon | Zéro ligne | 0 ligne, sans erreur | `tp8_18` |
| Ajouter un client à Bordeaux | Autorisé | `INSERT 0 1`, `id` 7 | `tp8_21` |
| Ajouter un client à Lyon | Refus RLS | `new row violates row-level security policy` | `tp8_21` |
| Modifier l'e-mail d'un client de Bordeaux | Autorisé | `UPDATE 1` | `tp8_22` |
| Modifier les clients de Lyon | `UPDATE 0` | `UPDATE 0` | `tp8_22` |
| Transférer son client vers Lyon | Refus RLS | `new row violates row-level security policy` | `tp8_22` |
| Modifier sa propre affectation | Refus de permission | `permission denied for table affectations` | `tp8_23` |
| Consulter sans affectation (bonus) | Zéro ligne | 0 ligne | `tp8_28` |
| Ajouter un client sans affectation (bonus) | Refus RLS | `new row violates row-level security policy` | `tp8_28` |

Bob et Chloé ne voient eux aussi que les deux clients de leur agence (`tp8_19` et `tp8_20`).

Un accès interdit ne donne pas toujours le même résultat, et la réponse indique quel niveau de protection a bloqué la commande. Zéro ligne vient de `USING`, l'erreur RLS vient de `WITH CHECK`, et `permission denied` vient des permissions classiques.

## Questions de compréhension

1. Pourquoi un filtre dans l'interface ne suffit pas : il ne protège que ceux qui passent par l'interface. Avec `psql`, pgAdmin ou un bug de l'application, un utilisateur pourrait lire toute la table. La RLS est appliquée par PostgreSQL à chaque requête, quel que soit l'outil utilisé.
2. Différence entre `GRANT SELECT` et une politique RLS : `GRANT SELECT` autorise à lire la table, la politique RLS décide quelles lignes sont visibles. Il faut les deux. À l'étape 8, le `GRANT` seul montrait les six clients, et à l'étape 9, la RLS sans politique n'en montrait aucun.
3. À quoi sert la table `affectations` : elle relie chaque compte PostgreSQL à son agence. Les politiques la consultent pour savoir quelles lignes ouvrir. Pour changer un commercial d'agence, il suffit de modifier une ligne, sans toucher aux politiques.
4. Pourquoi les commerciaux ne doivent pas pouvoir la modifier : ils pourraient se rattacher à une autre agence et voir ses clients. Les politiques continueraient de fonctionner, mais sur une information fausse.
5. Ce que contrôle `USING` : les lignes existantes que le compte peut voir ou cibler. Les autres sont ignorées sans erreur.
6. Ce que contrôle `WITH CHECK` : la nouvelle ligne d'un `INSERT`, ou la ligne après un `UPDATE`. Si elle ne respecte pas la condition, la commande échoue.
7. Pourquoi `UPDATE 0` sans erreur sur un client de Lyon : `USING` retire ces lignes avant la modification. Pour Alice, la requête est correcte mais ne trouve aucune ligne, comme si elle cherchait un client qui n'existe pas. L'absence d'erreur évite aussi de lui révéler que ces lignes existent.
8. Pourquoi le transfert vers Lyon provoque une erreur : le client est à Bordeaux, donc `USING` permet de le cibler. Une fois modifié, il serait à Lyon, et `WITH CHECK` refuse ce nouvel état. PostgreSQL annule la commande.
9. Pourquoi ne pas tester uniquement avec `nova_admin` : ce compte contourne la RLS, donc il voit toujours tout. Un test avec lui ne dirait pas si les politiques fonctionnent.
10. Que se passe-t-il sans affectation ? Le commercial ne voit aucun client et ne peut pas en ajouter, même dans son ancienne agence. Je l'ai vérifié à l'étape 16.
11. Pourquoi un compte partagé ne permet pas d'identifier chaque commercial : `current_user` donne le compte PostgreSQL, pas la personne. Si toute l'application se connecte avec le même compte, la valeur est identique pour tous et la politique ne peut pas les distinguer. Il faudrait que l'application transmette l'identité de l'utilisateur d'une autre façon, par exemple avec un paramètre de session qu'elle seule définit.

## Difficultés rencontrées

Lors du premier test avec Bob, j'ai collé la commande de connexion une deuxième fois dans `psql`, juste avant mes requêtes. PostgreSQL a pris le tout pour une seule instruction et a répondu `syntax error at or near "docker"`. Le `SELECT current_user` n'a donc pas été exécuté. La liste des clients était correcte, mais il manquait la preuve de l'identité. J'ai refait la connexion et le test après le bonus, et c'est cette capture qui est dans le compte rendu.

Pour Chloé, mes deux premières connexions ont été refusées avec `password authentication failed`, et la troisième a réussi. Cela confirme au passage que le mot de passe est bien vérifié quand la connexion passe par `-h postgres`.

## État en fin de TP

Le schéma `atelier_rls` contient 3 agences, 7 clients et 3 affectations. La RLS est active sur `clients` et `affectations`, avec quatre politiques. L'affectation d'Alice est rétablie. Le rôle `rls_commercial` et les trois comptes des commerciaux sont conservés. Les tables du schéma `ventes` n'ont pas été modifiées.
