# TP1 — Découvrir PostgreSQL et administrer une première base de données

**Entreprise :** Nova Services — **Base :** `nova_services`, schéma `ventes` — **Instance :** PostgreSQL 17.12 et pgAdmin 4 (Docker Compose) — **Date :** 26/11/2026 (mise en place), complété et vérifié le 03/12/2026

**Livrables :**
- [`../compose.yaml`](../compose.yaml) : environnement Docker (à la racine du dépôt).
- `sql/01_structure.sql` : schéma et tables.
- `sql/02_donnees.sql` : données initiales.
- `sql/03_requetes.sql` : toutes les requêtes du TP, mini-exercices compris.
- `captures/tp1_*.jpg` : captures du Query Tool de pgAdmin (Brave), une par requête.
- `preuves/` : sorties du terminal (commandes Docker) et premières sorties texte.

> **Outil utilisé :** toutes les requêtes SQL ont été exécutées dans le **Query Tool de pgAdmin** (serveur `Nova Services`, base `nova_services`, utilisateur `nova_admin`). Le terminal n'a servi qu'aux commandes Docker (`docker compose ps`, `down`, `up -d`, volumes).

> `.env` (mots de passe) et les volumes Docker ne sont pas transmis. `.gitignore` exclut `.env`, `backups/`, `*.dump`, `*.log` et `.DS_Store`.
> Note : la base a ensuite servi aux TP2 à TP5. Elle contient donc aussi le schéma `atelier_perf` du TP4, ce qui explique sa taille, ainsi que des rôles supplémentaires. Le volume `postgres_tablespace` a été ajouté à `compose.yaml` au TP4. Le reste du fichier est celui du TP1.

---

## 1. Environnement (étapes 1 et 2)

Preuve : `01_environnement.txt`.

| Élément | Valeur |
|---|---|
| Docker / Compose | Docker 26.1.5, Docker Compose 2.26.1 |
| `postgres` | image `postgres:17`, état **Up (healthy)**, port 5432 **non publié** sur l'hôte |
| `pgadmin` | image `dpage/pgadmin4:9`, **Up**, accessible sur `127.0.0.1:8085` (`HTTP/1.1 200 OK`) |
| Volumes | `nova-services-db_postgres_data`, `nova-services-db_pgadmin_data` |

**Un conteneur démarré garantit-il que son service est prêt à recevoir des connexions ?**
Non. « Démarré » veut seulement dire que le processus principal du conteneur a été lancé. Au démarrage, PostgreSQL doit encore initialiser ou relire son répertoire de données, rejouer les WAL et ouvrir son port, ce qui prend quelques secondes. C'est le rôle du `healthcheck` : `pg_isready` passe le conteneur à `healthy` seulement quand le serveur accepte réellement des connexions. `depends_on: condition: service_healthy` fait attendre pgAdmin jusqu'à ce moment. On le voit dans `12_persistance_down_up_pgadmin.txt` : `postgres-1 Started`, puis `Waiting`, puis `Healthy`, et seulement ensuite `pgadmin-1 Starting`.

## 2. Connexion pgAdmin (étape 3)

Serveur enregistré dans pgAdmin sous le nom `Nova Services` : hôte `postgres`, port `5432`, base de maintenance `postgres`, utilisateur `nova_admin`. Vérifications réseau (`11_psql_et_reseau.txt`) :
- depuis le conteneur pgAdmin, `postgres` se résout en `172.22.0.2`, l'adresse du conteneur PostgreSQL sur le réseau `nova-services-db_default` ;
- `postgres:5432` est joignable depuis pgAdmin ;
- `docker compose port postgres 5432` ne renvoie rien (`:0`) : PostgreSQL n'est **pas exposé** sur l'ordinateur.

## 3. Base de données (étape 4)

Capture : `tp1_01_base_version.jpg`.

![tp1_01_base_version](captures/tp1_01_base_version.jpg)
*tp1_01 — base version*

| base_actuelle | utilisateur | version_postgresql |
|---|---|---|
| `nova_services` | `nova_admin` | PostgreSQL 17.12 (Debian 17.12-1.pgdg13+1) |

`nova_services` appartient à `nova_admin` (encodage UTF8). `nova_admin` est superutilisateur (`rolsuper = t`), comme prévu par l'image.

## 4. Schéma et tables (étape 5)

Script : `sql/01_structure.sql`, exécuté en une seule transaction (`BEGIN` … `COMMIT`). Capture : `tp1_02_quatre_tables_comptages.jpg` (arborescence *Schemas → ventes → Tables (4)* dans l'Object Explorer) et `tp1_21_information_schema.jpg`.

![tp1_02_quatre_tables_comptages](captures/tp1_02_quatre_tables_comptages.jpg)
*tp1_02 — quatre tables comptages*

![tp1_21_information_schema](captures/tp1_21_information_schema.jpg)
*tp1_21 — information schema*

**Les quatre tables** : `clients`, `commandes`, `lignes_commande`, `produits`, visibles dans l'arborescence pgAdmin.

| Table | Clé primaire | Autres contraintes |
|---|---|---|
| `clients` | `id` (identité) | `clients_email_unique` |
| `produits` | `id` (identité) | `produits_prix_positif`, `produits_stock_positif` |
| `commandes` | `id` (identité) | `commandes_client_fk` → `clients(id)`, `commandes_statut_valide` |
| `lignes_commande` | `(commande_id, produit_id)` | `lignes_commande_fk`, `lignes_produit_fk`, `lignes_quantite_positive`, `lignes_prix_positif` |

**Pourquoi conserver `prix_unitaire` dans une ligne de commande alors que le produit a déjà un prix ?**
Le prix du catalogue change dans le temps (promotions, hausses). La ligne de commande enregistre le prix **au moment de la vente**. Sans cette colonne, changer `produits.prix` modifierait après coup le montant des commandes déjà passées, et donc les factures et le chiffre d'affaires. Elle permet aussi d'appliquer un prix négocié ou une remise à une commande précise.

## 5. Données fictives (étape 6)

Script : `sql/02_donnees.sql`, exécuté une seule fois le 26/11. Capture : `tp1_02_quatre_tables_comptages.jpg`.

| Table | Attendu après l'import | Observé le 03/12 |
|---|---|---|
| clients | 5 | 6 (5 + Farid Moreau, étape 8) |
| produits | 5 | 5 |
| commandes | 4 | 5 (4 + commande de Farid, étape 8) |
| lignes_commande | 6 | 6, puis **7** après le mini-exercice de l'étape 8 |

## 6. Consulter les données (étape 7)

Requêtes : `sql/03_requetes.sql`. Captures : `tp1_03_clients.jpg`, `tp1_04_clients_bordeaux.jpg`, `tp1_05_produits_prix.jpg`, `tp1_06_commandes_clients.jpg`, `tp1_07_mini_exercice_stock.jpg`.
- Clients de Bordeaux : Alice Martin et Diana Petit.
- Produits du plus cher au moins cher : Écran 24 pouces (189,90), Station USB-C (89,90), Clavier (49,90), Casque audio (39,90), Souris (24,90).
- `JOIN ventes.clients ON cl.id = co.client_id` associe chaque commande au nom de son client.

![tp1_03_clients](captures/tp1_03_clients.jpg)
*tp1_03 — clients*

![tp1_04_clients_bordeaux](captures/tp1_04_clients_bordeaux.jpg)
*tp1_04 — clients bordeaux*

![tp1_05_produits_prix](captures/tp1_05_produits_prix.jpg)
*tp1_05 — produits prix*

![tp1_06_commandes_clients](captures/tp1_06_commandes_clients.jpg)
*tp1_06 — commandes clients*

![tp1_07_mini_exercice_stock](captures/tp1_07_mini_exercice_stock.jpg)
*tp1_07 — mini exercice stock*

**Mini-exercice : produits dont le stock est inférieur à 35**
```sql
SELECT nom, prix, stock
FROM ventes.produits
WHERE stock < 35
ORDER BY stock;
```
Résultat : **Ecran 24 pouces (25)** et **Station USB-C (30)**, conforme à l'attendu.

## 7. Ajouter un client et une commande (étape 8)

Captures : `tp1_09_commande_farid.jpg`, `tp1_10_produit_clavier.jpg`, `tp1_11_insert_claviers_farid.jpg`, `tp1_08_montants_avant.jpg`, `tp1_12_montants_apres.jpg`.
- Client créé : `id 6`, **Farid Moreau**, `farid@example.com`, Toulouse.
- Commande créée en retrouvant le client par son email (`INSERT … SELECT … WHERE email = …`) : **commande 5**, `en_attente`, sans aucune ligne au départ.

![tp1_09_commande_farid](captures/tp1_09_commande_farid.jpg)
*tp1_09 — commande farid*

![tp1_10_produit_clavier](captures/tp1_10_produit_clavier.jpg)
*tp1_10 — produit clavier*

![tp1_11_insert_claviers_farid](captures/tp1_11_insert_claviers_farid.jpg)
*tp1_11 — insert claviers farid*

![tp1_08_montants_avant](captures/tp1_08_montants_avant.jpg)
*tp1_08 — montants avant*

![tp1_12_montants_apres](captures/tp1_12_montants_apres.jpg)
*tp1_12 — montants apres*

**Mini-exercice : ajouter deux claviers à cette commande**
1. Identifiant de la commande : `5`.
2. Identifiant du clavier : `1` (prix 49,90).
3. Insertion avec les identifiants trouvés aux deux étapes précédentes :
```sql
INSERT INTO ventes.lignes_commande
    (commande_id, produit_id, quantite, prix_unitaire)
VALUES (5, 1, 2, 49.90)
RETURNING commande_id, produit_id, quantite, prix_unitaire;
--  5 | 1 | 2 | 49.90
```
La ligne avait d'abord été insérée lors d'une première exécution. Pour refaire l'exercice dans pgAdmin, elle a été supprimée puis insérée de nouveau : l'état final est identique.

Variante sans supposer les identifiants (dans `sql/03_requetes.sql`) : `INSERT … SELECT co.id, p.id, 2, 49.90 FROM ventes.commandes co JOIN ventes.clients cl … CROSS JOIN ventes.produits p WHERE cl.email = 'farid@example.com' AND p.nom = 'Clavier'`.

**Résultat du calcul des montants** (requête 10.5, relancée après le mini-exercice) :

| numero_commande | client | montant |
|---|---|---|
| 1 | Alice Martin | 99.70 |
| 2 | Bob Bernard | 189.90 |
| 3 | Alice Martin | 114.80 |
| 4 | Charlie Robert | 79.80 |
| 5 | Farid Moreau | **99.80** |

La commande 5 vaut bien 2 × 49,90 = **99,80**. Avant l'ajout de la ligne (`tp1_08_montants_avant.jpg`), elle n'apparaissait pas dans le calcul : le `JOIN` sur `lignes_commande` écarte les commandes sans ligne.

## 8. Intégrité des données (étape 9)

Chaque test a été lancé seul dans le Query Tool, en auto-commit ; l'erreur s'affiche dans l'onglet **Messages**. Après les tests, les comptages sont inchangés : 6 clients, 5 produits, 5 commandes.

| Capture | Test | Contrainte concernée | Problème évité | Message d'erreur principal |
|---|---|---|---|---|
| `tp1_13_test_prix_negatif.jpg` | Produit à −10,00 € | `produits_prix_positif` (CHECK) | un prix négatif, qui fausserait les montants | `new row for relation "produits" violates check constraint "produits_prix_positif"` |
| `tp1_14_test_email_doublon.jpg` | Réutiliser `alice@example.com` | `clients_email_unique` (UNIQUE) | deux clients avec le même email : doublon, ambiguïté pour l'identification et les envois | `duplicate key value violates unique constraint "clients_email_unique"` |
| `tp1_15_test_client_inexistant.jpg` | Commande pour le client 999 | `commandes_client_fk` (FOREIGN KEY) | une commande « orpheline », rattachée à un client qui n'existe pas | `violates foreign key constraint "commandes_client_fk"` — `Key (client_id)=(999) is not present in table "clients".` |
| `tp1_16_test_statut_invalide.jpg` | Commande au statut `perdue` | `commandes_statut_valide` (CHECK) | un statut hors de la liste prévue, que l'application ne saurait pas traiter | `violates check constraint "commandes_statut_valide"` |
| `tp1_17_test_quantite_nulle.jpg` | Ligne de commande avec quantité 0 | `lignes_quantite_positive` (CHECK) | une ligne vide qui ne correspond à aucune vente | `violates check constraint "lignes_quantite_positive"` |
| `tp1_25_test_suppression_client.jpg` | Supprimer Alice (id 1) | `commandes_client_fk` (FOREIGN KEY, côté référencé) | supprimer un client en laissant ses commandes pointer vers rien | `update or delete on table "clients" violates foreign key constraint "commandes_client_fk"` — `Key (id)=(1) is still referenced from table "commandes".` |

![tp1_13_test_prix_negatif](captures/tp1_13_test_prix_negatif.jpg)
*Produit à −10,00 € (tp1_13 — test prix negatif)*

![tp1_14_test_email_doublon](captures/tp1_14_test_email_doublon.jpg)
*Réutiliser `alice@example.com` (tp1_14 — test email doublon)*

![tp1_15_test_client_inexistant](captures/tp1_15_test_client_inexistant.jpg)
*Commande pour le client 999 (tp1_15 — test client inexistant)*

![tp1_16_test_statut_invalide](captures/tp1_16_test_statut_invalide.jpg)
*Commande au statut `perdue` (tp1_16 — test statut invalide)*

![tp1_17_test_quantite_nulle](captures/tp1_17_test_quantite_nulle.jpg)
*Ligne de commande avec quantité 0 (tp1_17 — test quantite nulle)*

![tp1_25_test_suppression_client](captures/tp1_25_test_suppression_client.jpg)
*Supprimer Alice (id 1) (tp1_25 — test suppression client)*

**Deux erreurs de contrainte expliquées :**
- **CHECK `produits_prix_positif`** : PostgreSQL évalue `prix >= 0` sur la ligne avant de l'écrire. La condition est fausse, donc l'insertion entière est refusée. Le détail montre la ligne rejetée : `(7, Produit incorrect, -10.00, 5)`. L'identifiant 7 a quand même été pris dans la séquence : une séquence ne revient jamais en arrière, ce qui laisse un « trou » sans conséquence (l'identifiant 6 avait été consommé de la même façon lors de la première exécution du test).
- **FOREIGN KEY `commandes_client_fk` sur un `DELETE`** : la contrainte protège aussi la table référencée. Alice (id 1) a les commandes 1 et 3. Comme aucune action `ON DELETE` n'est définie (comportement `NO ACTION`), la suppression est refusée pour ne pas laisser de commandes sans client. Pour supprimer ce client, il faudrait d'abord traiter ses commandes, ou définir explicitement `ON DELETE CASCADE` ou `SET NULL`, selon la règle métier.

Ces règles sont appliquées par le serveur lui-même : elles protègent les données quel que soit le client utilisé (pgAdmin, psql ou application).

## 9. Annuler une modification (étape 10)

Les commandes ont été lancées dans le même Query Tool, donc la même session. Captures : `tp1_18_stock_avant_transaction.jpg`, `tp1_19_transaction_update.jpg` (pendant la transaction, pgAdmin affiche une icône d'horloge sur la connexion : transaction ouverte), `tp1_20_rollback.jpg`.

![tp1_18_stock_avant_transaction](captures/tp1_18_stock_avant_transaction.jpg)
*tp1_18 — stock avant transaction*

![tp1_19_transaction_update](captures/tp1_19_transaction_update.jpg)
*tp1_19 — transaction update*

![tp1_20_rollback](captures/tp1_20_rollback.jpg)
*tp1_20 — rollback*

| Moment | Commande | Stock du clavier |
|---|---|---|
| Avant | `SELECT nom, stock …` | **40** |
| Dans la transaction | `BEGIN; UPDATE … SET stock = stock - 2 …;` puis `SELECT` | **38** |
| Annulation | `ROLLBACK;` | — |
| Après | `SELECT nom, stock …` | **40** |

Le stock est bien revenu à sa valeur initiale. **`COMMIT;`** aurait validé la modification à la place de `ROLLBACK`, et le stock serait resté à 38 de façon définitive. Aucune transaction n'est restée ouverte après l'exercice.

## 10. Contrôles d'administration (étape 11)

Captures : `tp1_21_information_schema.jpg`, `tp1_22_taille_base.jpg`, `tp1_23_taille_tables.jpg`.
- `information_schema.tables` liste bien les **4 tables** de `ventes`.
- **Taille de la base** : `nova_services` fait **63 MB**. Ce chiffre comprend les 200 000 lignes du TP4 (`atelier_perf`). Une base vide comme `template1` occupe déjà 7,6 MB.

![tp1_22_taille_base](captures/tp1_22_taille_base.jpg)
*tp1_22 — taille base*

![tp1_23_taille_tables](captures/tp1_23_taille_tables.jpg)
*tp1_23 — taille tables*

| Table | Données | Index | Taille totale |
|---|---|---|---|
| clients | 8 192 octets | 32 kB | **40 kB** |
| commandes | 8 192 octets | 16 kB | **24 kB** |
| lignes_commande | 8 192 octets | 16 kB | **24 kB** |
| produits | 8 192 octets | 16 kB | **24 kB** |

**Pourquoi une base contenant quelques lignes occupe-t-elle plus que la taille du texte saisi ?**
- PostgreSQL stocke les données par **pages de 8 kB** : une table de 6 lignes occupe au moins une page entière.
- Chaque **index** a aussi ses propres pages. Les clés primaires et `UNIQUE` en créent : `clients` en a deux (`clients_pkey` et `clients_email_unique`), d'où ses 32 kB d'index.
- Chaque ligne porte un **en-tête** d'environ 23 octets (identifiants de transaction pour MVCC, etc.), ainsi que de l'alignement. D'anciennes versions de lignes peuvent aussi rester en attente du VACUUM.
- Toute base contient un **catalogue système** (tables `pg_class`, `pg_attribute`…), copié depuis `template1`. C'est déjà environ 7,5 MB avant toute donnée.
- La taille totale inclut aussi des fichiers annexes (carte d'espace libre `_fsm`, carte de visibilité `_vm`).

## 11. Persistance des données (étape 12)

Captures : `tp1_24_persistance_avant.jpg` et `tp1_26_persistance_apres.jpg` (Query Tool). Sortie du terminal : `preuves/12_persistance_down_up_pgadmin.txt`.

![tp1_24_persistance_avant](captures/tp1_24_persistance_avant.jpg)
*tp1_24 — persistance avant*

![tp1_26_persistance_apres](captures/tp1_26_persistance_apres.jpg)
*tp1_26 — persistance apres*

| | Avant | Après `docker compose down` puis `up -d` |
|---|---|---|
| Heure de la requête (UTC) | 10:27:59 | 10:31:45 |
| Démarrage du serveur (`pg_postmaster_start_time()`) | — | **10:28:11**, donc un nouveau processus PostgreSQL |
| Conteneurs | `postgres-1`, `pgadmin-1` | **supprimés** par `down`, puis recréés par `up -d` |
| Volumes | `postgres_data`, `pgadmin_data`, `postgres_tablespace` | les mêmes, **conservés** par `down` |
| **Nombre de clients** | **6** | **6** |

Après la recréation du conteneur pgAdmin, il a fallu se reconnecter à l'interface. Le serveur `Nova Services` et le contenu du Query Tool étaient conservés, car ils sont stockés dans le volume `pgadmin_data`.

`docker compose down` a supprimé les conteneurs et le réseau, mais pas les volumes nommés (pas d'option `-v`). Les nouveaux conteneurs ont remonté le même volume `postgres_data` : toutes les données sont là (6 clients, 5 produits, 5 commandes, 7 lignes). Aucune réinitialisation n'a eu lieu, puisque le répertoire de données existait déjà.

**Vérification complémentaire avec psql** (`11_psql_et_reseau.txt`, réalisée lors de la première exécution) : `docker compose exec postgres psql -h 127.0.0.1 -U nova_admin -d nova_services -W` renvoie `nova_services | nova_admin`, `count = 6`, et `\dt ventes.*` liste les 4 tables. `\dt` et `\q` sont des méta-commandes du client psql : elles ne sont pas envoyées au serveur et ne fonctionnent donc pas dans le Query Tool de pgAdmin.

## 12. Questions de compréhension

1. **Quelle différence entre PostgreSQL et pgAdmin ?**
   PostgreSQL est le **serveur** de base de données : il stocke les données, exécute le SQL, applique les contraintes et gère les transactions. pgAdmin est un **client** web d'administration : il envoie des requêtes au serveur et affiche les résultats, mais ne stocke aucune donnée métier. On peut utiliser PostgreSQL sans pgAdmin (psql, une application), mais pgAdmin ne sert à rien sans serveur.

2. **Quelle différence entre une base, un schéma et une table ?**
   Une **base** (`nova_services`) est un ensemble isolé : une connexion se fait à une seule base. Un **schéma** (`ventes`) est un espace de noms dans une base, qui regroupe des objets et sur lequel on peut donner des droits. Une **table** (`ventes.clients`) contient les lignes de données. La hiérarchie est donc : instance → base → schéma → table.

3. **Pourquoi pgAdmin utilise-t-il `postgres` comme adresse du serveur ?**
   pgAdmin tourne dans son propre conteneur : pour lui, `localhost` désigne ce conteneur, où aucun PostgreSQL n'écoute. Sur le réseau créé par Compose, le DNS interne de Docker résout le **nom du service** `postgres` vers l'adresse du conteneur PostgreSQL (`172.22.0.2` ici). PostgreSQL n'étant pas publié sur l'hôte, c'est le seul chemin d'accès.

4. **À quoi sert une clé primaire ?**
   À identifier chaque ligne de façon **unique et sûre** : elle est `NOT NULL`, unique, et un index l'accompagne. Les clés étrangères s'appuient sur elle pour faire référence à une ligne, et elle permet de modifier ou supprimer exactement la bonne ligne. Dans `lignes_commande`, la clé composite `(commande_id, produit_id)` empêche aussi qu'un même produit apparaisse deux fois dans une commande.

5. **Quel problème une clé étrangère permet-elle d'éviter ?**
   Les références vers des données qui n'existent pas, appelées **orphelins** : une commande pour un client inexistant (test 999999), ou la suppression d'un client qui a encore des commandes (test Alice). Elle garantit l'**intégrité référentielle** entre les tables, quel que soit l'outil qui écrit.

6. **Pourquoi associer `NOT NULL` et `CHECK` sur le prix ?**
   Ils couvrent deux cas différents. `NOT NULL` impose qu'un prix soit renseigné. `CHECK (prix >= 0)` impose une valeur valide. Seul, un `CHECK` **laisse passer `NULL`**, car une condition évaluée à « inconnu » n'est pas un échec. Il faut donc les deux pour garantir un prix présent et positif.

7. **Pourquoi conserver le prix de vente dans la ligne de commande ?**
   Pour garder une trace exacte de la vente : le montant d'une commande ne doit pas changer quand le prix du catalogue évolue. C'est indispensable pour la facturation, la comptabilité et le calcul du chiffre d'affaires, et cela permet aussi les prix négociés ou les remises.

8. **Quelle différence entre `COMMIT` et `ROLLBACK` ?**
   `COMMIT` **valide** définitivement toutes les modifications de la transaction et les rend visibles aux autres sessions. `ROLLBACK` les **annule** toutes, et la base revient à son état d'avant `BEGIN` (stock 38 → 40 à l'étape 10). Dans les deux cas, la transaction se termine et ses verrous sont libérés.

9. **Pourquoi les données survivent-elles à la recréation des conteneurs ?**
   Les fichiers de PostgreSQL (`/var/lib/postgresql/data`) ne sont pas dans la couche du conteneur mais dans le **volume nommé** `postgres_data`, géré par Docker indépendamment du conteneur. `docker compose down` supprime le conteneur mais garde le volume. Le nouveau conteneur monte ce même volume et retrouve la base telle quelle. Seul `down -v` ou `docker volume rm` supprimerait les données.

10. **Pourquoi un volume Docker ne remplace-t-il pas une sauvegarde ?**
    Le volume n'est qu'**une seule copie**, sur le même disque que le serveur. Il disparaît avec une panne ou la perte du disque, ou avec un `docker compose down -v`. Une erreur humaine (`DELETE` ou `DROP` validé) ou une corruption y est aussi enregistrée immédiatement, sans retour arrière possible. Une sauvegarde est une copie **indépendante**, stockée ailleurs, datée, que l'on peut restaurer à un état antérieur et dont on teste la restauration (TP3).

## 13. État en fin de TP

- 4 tables dans `ventes` : 6 clients, 5 produits, 5 commandes, 7 lignes de commande. La commande de Farid vaut 99,80.
- Stock du clavier : 40. Aucune transaction ouverte.
- Conteneurs recréés et `healthy`, volumes intacts.
- Pour terminer la séance en conservant l'environnement : `docker compose stop` ; pour reprendre : `docker compose start`.
