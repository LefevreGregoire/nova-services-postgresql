# TP2 — Sécuriser les accès à PostgreSQL avec les rôles et les permissions

**Entreprise :** Nova Services — **Base :** `nova_services` (PostgreSQL 17, Docker)
**Script livré :** `sql/04_roles_permissions.sql` (sans mot de passe)
**Outil utilisé :** **pgAdmin 4** (Query Tool). Chaque compte a sa propre connexion :
- « Nova Services » pour `nova_admin` ;
- « Nova — Alice » pour `alice_analyste` ;
- « Nova — Application » pour `nova_app`.

Les tests passent donc par de **vraies connexions** avec les comptes testés.
**Preuves :** `captures/tp2_01` à `tp2_36`.

> Les mots de passe d'`alice_analyste` et de `nova_app` ont été définis hors script et sont conservés uniquement dans `.env`, qui est exclu par `.gitignore`. Dans pgAdmin, ils ont été saisis à la création des connexions.

---

## 1. Rôles créés

| Nom | Type | LOGIN | Appartenance | Fonction |
|---|---|---|---|---|
| `nova_admin` | Compte existant | oui | — | Administration (propriétaire, superutilisateur) |
| `nova_lecture` | Groupe | non | — | Consultation |
| `nova_application` | Groupe | non | — | Opérations applicatives autorisées |
| `alice_analyste` | Compte humain | oui | `nova_lecture` | Analyste |
| `nova_app` | Compte applicatif | oui | `nova_application` | Application commerciale |

Capture : `tp2_05_appartenances.jpg` (`pg_auth_members`). On y voit `nova_application → nova_app` et `nova_lecture → alice_analyste`, avec deux membres `LOGIN`.

![tp2_05_appartenances](captures/tp2_05_appartenances.jpg)
*tp2_05 — appartenances*

## 2. Matrice des permissions — résultats observés

| Opération | Alice attendu | Alice observé | Application attendu | Application observé |
|---|---|---|---|---|
| Consulter les quatre tables métier | Autorisée | ✅ Autorisée (6 clients lus) | Autorisée | ✅ Autorisée |
| Ajouter un client | Refusée | ✅ `permission denied for table clients` | Autorisée | ✅ client inséré (`RETURNING` id 11), annulé par `ROLLBACK` |
| Ajouter une commande et ses lignes | Refusée | ✅ Refusée (aucun droit `INSERT`, voir `has_table_privilege`) | Autorisée | ✅ commande 10 et sa ligne insérées, puis annulées |
| Modifier le stock | Refusée | ✅ `permission denied for table produits` | Autorisée | ✅ Clavier passe de 40 à 41 dans la transaction, revient à 40 après `ROLLBACK` |
| Modifier le statut d'une commande | Refusée | ✅ Refusée | Autorisée | ✅ `UPDATE 0` (succès, `WHERE FALSE`) |
| Modifier le prix d'un produit | Refusée | ✅ Refusée | Refusée | ✅ `permission denied for table produits` |
| Supprimer des lignes | Refusée | ✅ `permission denied for table commandes` | Refusée | ✅ `permission denied for table commandes` |
| Créer une table dans `ventes` | Refusée | ✅ `permission denied for schema ventes` | Refusée | ✅ `permission denied for schema ventes` |
| Supprimer une table de l'administrateur | Refusée | ✅ Refusée (non propriétaire) | Refusée | ✅ `must be owner of table tp2_test_suppression` |

Contrôles supplémentaires côté application, tous les deux refusés :
- remplacer le client d'une commande (`UPDATE … SET client_id`) ;
- ajouter un produit au catalogue.

> Les identifiants obtenus pendant les tests (11 pour le client, 10 pour la commande) sont plus grands que le nombre de lignes. Une séquence avance même quand la transaction est annulée : les tests précédents avaient déjà consommé des valeurs.

### Permissions effectives (`has_*_privilege`, capture `tp2_23`)

| alice_connexion | alice_schema | alice_lecture | alice_insertion | app_modification_stock | app_modification_prix | app_suppression_commandes |
|---|---|---|---|---|---|---|
| true | true | true | false | true | false | false |

![tp2_23_permissions_effectives](captures/tp2_23_permissions_effectives.jpg)
*tp2_23 — permissions effectives*

ACL des tables et des colonnes (`pg_class.relacl`, `pg_attribute.attacl`, capture `tp2_24`). Cette requête remplace `\dp` de psql :

| Table | Droits table | Droits colonnes |
|---|---|---|
| clients | `nova_lecture=r`, `nova_application=ar` | — |
| commandes | `nova_lecture=r`, `nova_application=ar` | `statut : nova_application=w` |
| lignes_commande | `nova_lecture=r`, `nova_application=ar` | — |
| produits | `nova_lecture=r`, `nova_application=r` | `stock : nova_application=w` |

![tp2_24_privileges_tables_colonnes](captures/tp2_24_privileges_tables_colonnes.jpg)
*tp2_24 — privileges tables colonnes*

Signification des lettres : `r` = SELECT, `a` = INSERT, `w` = UPDATE. `nova_admin` détient tous les droits (`arwdDxtm`).

## 3. Preuves demandées (captures pgAdmin)

| Livrable | Capture(s) |
|---|---|
| Lecture autorisée pour Alice | `tp2_01_alice_lecture_autorisee.jpg`, `tp2_32_alice_reconnectee.jpg` |
| Écriture refusée pour Alice | `tp2_02_alice_insertion_refusee.jpg`, `tp2_03_alice_modification_refusee.jpg`, `tp2_04_alice_suppression_refusee.jpg`, `tp2_26_alice_creation_table_refusee.jpg` |
| Vraie connexion de l'application | `tp2_06_application_identite.jpg` (`session_user = nova_app`) |
| Insertions autorisées (annulées) | `tp2_07_application_insertion_client.jpg`, `tp2_08_application_commande_ligne.jpg` |
| Modification du stock autorisée pour l'application | `tp2_09_application_stock_autorise.jpg` (41), puis `tp2_10_application_rollback_verification.jpg` (stock 40, client de test absent) |
| Modification du statut autorisée | `tp2_11_application_statut_autorise.jpg` (`UPDATE 0`) |
| Modification du prix refusée | `tp2_12_application_prix_refuse.jpg` |
| Autres refus de l'application | `tp2_13_application_client_commande_refuse.jpg`, `tp2_14_application_ajout_produit_refuse.jpg`, `tp2_15_application_suppression_refusee.jpg` |
| Protection de la structure | `tp2_16_structure_creation_admin.jpg`, `tp2_17_structure_suppression_refusee.jpg`, `tp2_18_structure_creation_refusee.jpg` |
| REVOKE puis GRANT de `UPDATE(stock)` | `tp2_19_nettoyage_et_revoke.jpg`, `tp2_20_test_apres_revoke.jpg` (refus), `tp2_21_grant.jpg`, `tp2_22_test_apres_grant.jpg` (`UPDATE 0`) |
| Permissions effectives | `tp2_23_permissions_effectives.jpg`, `tp2_24_privileges_tables_colonnes.jpg` |
| Désactivation d'Alice | voir le scénario ci-dessous |
| Bonus `ALTER DEFAULT PRIVILEGES` | `tp2_33_bonus_default_privileges.jpg`, `tp2_34_bonus_lecture_alice.jpg`, `tp2_35_bonus_nettoyage.jpg` |
| État final | `tp2_36_etat_final.jpg` |

![tp2_01_alice_lecture_autorisee](captures/tp2_01_alice_lecture_autorisee.jpg)
*Lecture autorisée pour Alice (tp2_01 — alice lecture autorisee)*

![tp2_32_alice_reconnectee](captures/tp2_32_alice_reconnectee.jpg)
*Lecture autorisée pour Alice (tp2_32 — alice reconnectee)*

![tp2_02_alice_insertion_refusee](captures/tp2_02_alice_insertion_refusee.jpg)
*Écriture refusée pour Alice (tp2_02 — alice insertion refusee)*

![tp2_03_alice_modification_refusee](captures/tp2_03_alice_modification_refusee.jpg)
*Écriture refusée pour Alice (tp2_03 — alice modification refusee)*

![tp2_04_alice_suppression_refusee](captures/tp2_04_alice_suppression_refusee.jpg)
*Écriture refusée pour Alice (tp2_04 — alice suppression refusee)*

![tp2_26_alice_creation_table_refusee](captures/tp2_26_alice_creation_table_refusee.jpg)
*Écriture refusée pour Alice (tp2_26 — alice creation table refusee)*

![tp2_06_application_identite](captures/tp2_06_application_identite.jpg)
*Vraie connexion de l'application (tp2_06 — application identite)*

![tp2_07_application_insertion_client](captures/tp2_07_application_insertion_client.jpg)
*Insertions autorisées (annulées) (tp2_07 — application insertion client)*

![tp2_08_application_commande_ligne](captures/tp2_08_application_commande_ligne.jpg)
*Insertions autorisées (annulées) (tp2_08 — application commande ligne)*

![tp2_09_application_stock_autorise](captures/tp2_09_application_stock_autorise.jpg)
*Modification du stock autorisée pour l'application (tp2_09 — application stock autorise)*

![tp2_10_application_rollback_verification](captures/tp2_10_application_rollback_verification.jpg)
*Modification du stock autorisée pour l'application (tp2_10 — application rollback verification)*

![tp2_11_application_statut_autorise](captures/tp2_11_application_statut_autorise.jpg)
*Modification du statut autorisée (tp2_11 — application statut autorise)*

![tp2_12_application_prix_refuse](captures/tp2_12_application_prix_refuse.jpg)
*Modification du prix refusée (tp2_12 — application prix refuse)*

![tp2_13_application_client_commande_refuse](captures/tp2_13_application_client_commande_refuse.jpg)
*Autres refus de l'application (tp2_13 — application client commande refuse)*

![tp2_14_application_ajout_produit_refuse](captures/tp2_14_application_ajout_produit_refuse.jpg)
*Autres refus de l'application (tp2_14 — application ajout produit refuse)*

![tp2_15_application_suppression_refusee](captures/tp2_15_application_suppression_refusee.jpg)
*Autres refus de l'application (tp2_15 — application suppression refusee)*

![tp2_16_structure_creation_admin](captures/tp2_16_structure_creation_admin.jpg)
*Protection de la structure (tp2_16 — structure creation admin)*

![tp2_17_structure_suppression_refusee](captures/tp2_17_structure_suppression_refusee.jpg)
*Protection de la structure (tp2_17 — structure suppression refusee)*

![tp2_18_structure_creation_refusee](captures/tp2_18_structure_creation_refusee.jpg)
*Protection de la structure (tp2_18 — structure creation refusee)*

![tp2_19_nettoyage_et_revoke](captures/tp2_19_nettoyage_et_revoke.jpg)
*REVOKE puis GRANT de `UPDATE(stock)` (tp2_19 — nettoyage et revoke)*

![tp2_20_test_apres_revoke](captures/tp2_20_test_apres_revoke.jpg)
*REVOKE puis GRANT de `UPDATE(stock)` (tp2_20 — test apres revoke)*

![tp2_21_grant](captures/tp2_21_grant.jpg)
*REVOKE puis GRANT de `UPDATE(stock)` (tp2_21 — grant)*

![tp2_22_test_apres_grant](captures/tp2_22_test_apres_grant.jpg)
*REVOKE puis GRANT de `UPDATE(stock)` (tp2_22 — test apres grant)*

![tp2_33_bonus_default_privileges](captures/tp2_33_bonus_default_privileges.jpg)
*Bonus `ALTER DEFAULT PRIVILEGES` (tp2_33 — bonus default privileges)*

![tp2_34_bonus_lecture_alice](captures/tp2_34_bonus_lecture_alice.jpg)
*Bonus `ALTER DEFAULT PRIVILEGES` (tp2_34 — bonus lecture alice)*

![tp2_35_bonus_nettoyage](captures/tp2_35_bonus_nettoyage.jpg)
*Bonus `ALTER DEFAULT PRIVILEGES` (tp2_35 — bonus nettoyage)*

![tp2_36_etat_final](captures/tp2_36_etat_final.jpg)
*État final (tp2_36 — etat final)*

### Désactivation d'Alice, pas à pas

1. Alice a une session pgAdmin ouverte : PID 2250, `session_user = alice_analyste` (`tp2_25`).

   ![tp2_25_alice_session_ouverte](captures/tp2_25_alice_session_ouverte.jpg)
   *tp2_25 — alice session ouverte*

2. `ALTER ROLE alice_analyste NOLOGIN;` : `rolcanlogin = false`, mais **les deux sessions pgAdmin d'Alice (2216, 2250) sont toujours là** (`tp2_27`).

   ![tp2_27_alice_nologin_sessions_restantes](captures/tp2_27_alice_nologin_sessions_restantes.jpg)
   *tp2_27 — alice nologin sessions restantes*

3. Une nouvelle connexion d'Alice (ouverture de la base `postgres` dans l'arbre) est refusée par pgAdmin : `FATAL: role "alice_analyste" is not permitted to log in` (`tp2_28_alice_connexion_refusee.jpg`).

   ![tp2_28_alice_connexion_refusee](captures/tp2_28_alice_connexion_refusee.jpg)
   *tp2_28 — alice connexion refusee*

4. `pg_terminate_backend(pid)` sur ses sessions renvoie `true` pour 2216 et 2250 (`tp2_29`).

   ![tp2_29_terminate_sessions_alice](captures/tp2_29_terminate_sessions_alice.jpg)
   *tp2_29 — terminate sessions alice*

5. `ALTER ROLE alice_analyste LOGIN;` remet `rolcanlogin` à `true` (`tp2_30`).

   ![tp2_30_alice_reactivee](captures/tp2_30_alice_reactivee.jpg)
   *tp2_30 — alice reactivee*

6. Dans l'onglet d'Alice, pgAdmin signale « The application has lost the database connection » (`tp2_31`). C'est l'effet du `pg_terminate_backend`.

   ![tp2_31_alice_connexion_perdue](captures/tp2_31_alice_connexion_perdue.jpg)
   *tp2_31 — alice connexion perdue*

7. Après reconnexion, Alice a un nouveau PID (2388) et lit de nouveau ses 6 clients (`tp2_32`).

## 4. Questions de compréhension

**Pourquoi ne pas utiliser `GRANT ALL` pour simplifier ?**
`GRANT ALL` donnerait aussi `DELETE`, `TRUNCATE`, `UPDATE` sur toutes les colonnes (dont `prix`), `REFERENCES` et `TRIGGER`. Cela violerait le principe du moindre privilège : une erreur applicative ou une injection SQL pourrait vider ou altérer les tables. On n'accorde que ce que l'usage exige.

**Pourquoi l'application peut-elle modifier `stock` mais pas `prix`, dans la même table ?**
Parce que le privilège `UPDATE` a été accordé au niveau colonne : `GRANT UPDATE (stock) ON ventes.produits`. PostgreSQL vérifie le droit pour chaque colonne présente dans le `SET` ; `prix` n'étant pas couverte (et aucun `UPDATE` au niveau table n'existant), la requête est refusée.

1. **Authentification vs autorisation** — L'authentification vérifie *qui* se connecte (rôle + mot de passe, règles `pg_hba.conf`, attribut `LOGIN`). L'autorisation détermine *ce que* ce rôle peut faire une fois connecté (`GRANT`/`REVOKE` sur bases, schémas, tables, colonnes).
2. **LOGIN vs NOLOGIN** — Un rôle `LOGIN` peut ouvrir une session : c'est un compte. Un rôle `NOLOGIN` ne peut pas se connecter : il sert de groupe porteur de permissions dont héritent ses membres.
3. **Intérêt des groupes** — Les droits sont définis une seule fois (RBAC). Ajouter un analyste se résume à `GRANT nova_lecture TO …`, le retirer à un `REVOKE`. Moins de répétitions, moins d'oublis, des droits homogènes et plus faciles à auditer.
4. **Pourquoi `CONNECT` ne suffit pas** — Les privilèges sont hiérarchiques et indépendants : `CONNECT` sur la base, puis `USAGE` sur le schéma pour y accéder aux objets, puis `SELECT` (ou autre) sur chaque table. Sans les niveaux inférieurs, on obtient `permission denied for schema` ou `for table`.
5. **`USAGE` vs `CREATE` sur un schéma** — `USAGE` permet de résoudre et d'utiliser les objets du schéma (sous réserve des droits sur ces objets). `CREATE` permet d'y créer de nouveaux objets. Les groupes n'ont que `USAGE`, d'où `permission denied for schema ventes` lors du `CREATE TABLE`.
6. **Limiter `UPDATE` à certaines colonnes** — Pour que l'application ne fasse que ce qui relève de son métier (stock, statut) et ne puisse pas changer un prix de catalogue ou réattribuer une commande à un autre client, même en cas de bug ou de compromission.
7. **Tester avec de vraies connexions** — Depuis `nova_admin` (superutilisateur), tout réussit : le test ne prouverait rien. Seule une session ouverte avec le compte réel (`session_user` = le compte) montre les droits effectivement appliqués, y compris l'authentification (mot de passe, `LOGIN`, `CONNECT`).
8. **Pourquoi `REVOKE` ne garantit pas toujours la disparition d'un accès** — Un rôle peut détenir le même droit par plusieurs chemins : attribué directement au compte, via `PUBLIC`, via un autre groupe, en tant que propriétaire de l'objet ou superutilisateur. `REVOKE` ne retire que l'attribution visée. Il faut vérifier avec `has_*_privilege` ou les ACL (`pg_class.relacl`, onglet *Security* de pgAdmin).
9. **`NOLOGIN` ferme-t-il les connexions existantes ?** — Non. Il empêche seulement les nouvelles connexions. Les sessions ouvertes doivent être terminées avec `pg_terminate_backend(pid)` (qui annule leurs transactions non validées).
10. **À quoi sert `ALTER DEFAULT PRIVILEGES` ?** — À définir les droits appliqués automatiquement aux objets *créés plus tard* par un rôle donné (ici `nova_admin`) dans un schéma donné. Cela ne modifie pas les objets existants. Démontré dans le bonus : Alice a pu lire `tp2_evenements` sans `GRANT` explicite. La règle a ensuite été retirée (`pg_default_acl` vide).

## 5. État en fin de TP (vérifié, capture `tp2_36_etat_final.jpg`)

- `alice_analyste` est réactivée (`LOGIN`) et peut lire les données.
- `nova_lecture` et `nova_application` restent des groupes `NOLOGIN`.
- `nova_app` possède exactement les droits de la matrice. `UPDATE(stock)` a été rétabli pour `nova_application`.
- Aucune transaction ouverte (`idle in transaction` : 0).
- Tables de test supprimées : seules les 4 tables métier restent dans `ventes`.
- Données métier : 6 clients, 5 produits, 5 commandes, 7 lignes de commande. La 7ᵉ ligne vient du TP1 (ajout de claviers à la commande de Farid). Tous les tests du TP2 ont été annulés.
- Aucun privilège par défaut résiduel (`pg_default_acl` : 0).
