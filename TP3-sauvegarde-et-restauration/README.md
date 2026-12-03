# TP3 — Sauvegarder, restaurer et préparer la reprise d'une base PostgreSQL

**Entreprise :** Nova Services — **Instance :** PostgreSQL 17 (Docker Compose) — **Date :** 30/11/2026
**Outil utilisé :** SQL dans le Query Tool de pgAdmin (captures `captures/tp3_*.jpg`). Terminal uniquement pour `pg_dump`, `pg_restore`, `sha256sum` et `pg_dumpall` (sorties dans `preuves/`).
**Archives produites (hors Git, dossier `backups/` en `700`, fichiers en `600`) :**

| Fichier | Contenu |
|---|---|
| `backups/nova_services_20261130_144031.dump` | Sauvegarde logique `pg_dump --format=custom` (11 Ko) |
| `backups/nova_services_20261130_144031.dump.sha256` | Empreinte SHA-256 de l'archive |
| `backups/globals_20261130_144031.sql` | Rôles et appartenances (`pg_dumpall --globals-only --no-role-passwords`) |

---

## 1. Stratégie de sauvegarde (étape 1)

Objectifs : **RPO ≤ 24 h**, **RTO ≤ 30 min**, historique de plusieurs jours.

| Élément | Choix |
|---|---|
| Méthode | Sauvegarde logique complète (`pg_dump`, format custom) |
| Périmètre | Structure, données et permissions de la base |
| Fréquence | Toutes les 12 h (marge par rapport au RPO de 24 h) |
| Rôles | Export `pg_dumpall --globals-only` après chaque modification de comptes ou d'appartenances |
| Conservation | 7 jours de sauvegardes régulières |
| Stockage | Copie locale de travail + copie indépendante du serveur (hors machine) |
| Protection | Droits restreints (`umask 077`, dossier `700`), chiffrement adapté au stockage distant |
| Surveillance | Alerte en cas d'échec ou si la dernière sauvegarde a plus de 12 h |
| Tests | Restauration régulière et après tout changement important |

**Question : si deux sauvegardes successives échouent, la fréquence prévue suffit-elle à garantir le RPO ?**
Non. Avec une sauvegarde toutes les 12 h, deux échecs consécutifs font que la dernière sauvegarde valide date de plus de 24 h au moment du troisième créneau, ce qui dépasse le RPO. La fréquence ne suffit pas : il faut une **surveillance** qui alerte dès le premier échec (ou dès qu'une sauvegarde est trop ancienne) pour relancer manuellement.

## 2. Vérification de l'environnement (étape 2)

Requêtes exécutées dans pgAdmin (Query Tool `nova_services`, compte `nova_admin`) :
- Identité : base `nova_services`, compte `nova_admin`, rôle actif `nova_admin`.
- Rôles du TP2 : `alice_analyste` et `nova_app` → `rolcanlogin = true` ; `nova_lecture`, `nova_application` → `false` (groupes).

## 3. État de référence (étape 3) — avant sauvegarde

Captures pgAdmin : `tp3_01_reference_comptages.jpg`, `tp3_02_reference_montants.jpg`

![tp3_01_reference_comptages](captures/tp3_01_reference_comptages.jpg)
*tp3_01 — reference comptages*

![tp3_02_reference_montants](captures/tp3_02_reference_montants.jpg)
*tp3_02 — reference montants*

| Table | Lignes |
|---|---|
| clients | 6 |
| produits | 5 |
| commandes | 5 |
| lignes_commande | 6 |

**Montant total des lignes de commande : 484,20**

| Commande | Client | Montant |
|---|---|---|
| 1 | Alice Martin | 99,70 |
| 2 | Bob Bernard | 189,90 |
| 3 | Alice Martin | 114,80 |
| 4 | Charlie Robert | 79,80 |
| 5 | Farid Moreau | 0 |

## 4. Commandes utilisées (sans secret)

```bash
# Étape 4 — sauvegarde
umask 077
mkdir -p backups
chmod 700 backups
grep -E '^(\.env|backups/)$' .gitignore        # .env et backups/ sont bien ignorés

TP3_DATE=$(date +%Y%m%d_%H%M%S)
TP3_BACKUP="backups/nova_services_${TP3_DATE}.dump"
if docker compose exec -T postgres pg_dump -U nova_admin -d nova_services --format=custom \
     > "${TP3_BACKUP}.partial"
then mv "${TP3_BACKUP}.partial" "$TP3_BACKUP"; printf 'Sauvegarde créée : %s\n' "$TP3_BACKUP"
else printf 'ÉCHEC : ne pas utiliser le fichier .partial.\n'; fi

# Étape 5 — vérification du fichier
ls -lh "$TP3_BACKUP"
docker compose exec -T postgres pg_restore --list < "$TP3_BACKUP"
sha256sum "$TP3_BACKUP" > "${TP3_BACKUP}.sha256"
sha256sum -c "${TP3_BACKUP}.sha256"

# Étape 6 — export des rôles (sans empreintes de mots de passe)
TP3_GLOBALS="backups/globals_${TP3_DATE}.sql"
if docker compose exec -T postgres pg_dumpall -U nova_admin --globals-only --no-role-passwords \
     > "${TP3_GLOBALS}.partial"
then mv "${TP3_GLOBALS}.partial" "$TP3_GLOBALS"; printf 'Objets globaux exportés : %s\n' "$TP3_GLOBALS"
else printf 'ÉCHEC de l’export des objets globaux.\n'; fi

# Étape 7 — restauration dans la copie incident
docker compose exec -T postgres pg_restore -U nova_admin --dbname=nova_services_incident \
     --single-transaction --exit-on-error < "$TP3_BACKUP"
echo $?

# Étape 10 — restauration mesurée dans la base de reprise
TP3_RESTORE_DEBUT=$(date +%s)
if docker compose exec -T postgres pg_restore -U nova_admin --dbname=nova_services_restauree \
     --clean --if-exists --single-transaction --exit-on-error < "$TP3_BACKUP"
then TP3_RESTORE_FIN=$(date +%s)
     printf 'Restauration terminée en %s secondes.\n' "$((TP3_RESTORE_FIN - TP3_RESTORE_DEBUT))"
else printf 'ÉCHEC : restauration annulée. Examiner les erreurs avant de poursuivre.\n'; fi

```

SQL exécuté dans pgAdmin (Query Tool de la base `postgres`, Auto-commit activé, commande `CREATE DATABASE` exécutée seule) :

```sql
CREATE DATABASE nova_services_incident WITH OWNER = nova_admin TEMPLATE = template0;
REVOKE ALL PRIVILEGES ON DATABASE nova_services_incident FROM PUBLIC;
GRANT CONNECT ON DATABASE nova_services_incident TO nova_lecture, nova_application;

CREATE DATABASE nova_services_restauree WITH OWNER = nova_admin TEMPLATE = template0;
REVOKE ALL PRIVILEGES ON DATABASE nova_services_restauree FROM PUBLIC;
GRANT CONNECT ON DATABASE nova_services_restauree TO nova_lecture, nova_application;
```

## 5. Résultats de la sauvegarde (étapes 4 à 6)

- **Sauvegarde :** `Sauvegarde créée : backups/nova_services_20261130_144031.dump` (11 Ko, droits `-rw-------`). Preuve : `02_sauvegarde.txt`.
- **Contenu de l'archive** (`pg_restore --list`, preuve : `03_contenu_archive.txt`) : on y trouve le `SCHEMA ventes`, les 4 `TABLE`, les 3 `SEQUENCE`, les 4 `TABLE DATA`, les 5 `CONSTRAINT` (clés primaires et unicité de l'email), les 3 `FK CONSTRAINT`, ainsi que les entrées `ACL` du schéma, des tables et des colonnes (`commandes.statut`, `produits.stock`).
- **Contrôle d'empreinte** (preuve : `04_empreinte.txt`) :
  ```
  8392c3b3a0479612c3f3acac56d13125268384aecf48a8c0b91c07122a775ed0  backups/nova_services_20261130_144031.dump
  backups/nova_services_20261130_144031.dump: OK
  ```
- **Export des rôles** (preuve : `05_export_roles.txt`) : il contient les `CREATE ROLE` / `ALTER ROLE` des 5 rôles et les deux `GRANT nova_… TO …`, sans aucune empreinte de mot de passe. Il n'a **pas** été réimporté sur l'instance, puisque les rôles y existent déjà.

## 6. Copie et incident (étapes 7 à 9)

- La restauration dans `nova_services_incident` renvoie le **code retour 0** (preuve : `06_restauration_copie_incident.txt`). Les contrôles de l'étape 3, relancés dans pgAdmin sur la copie, sont identiques (6/5/5/6, 484,20, mêmes montants par commande).
- **Étape 8 :** ajout dans la copie du client `Client apres sauvegarde` (`apres-sauvegarde-tp3@example.com`, id 9). La vérification renvoie 1 ligne.
  - *Cette ligne pourra-t-elle être récupérée depuis la sauvegarde de l'étape 4 ?* **Non.** Elle a été créée après la sauvegarde de 14:40:31, donc elle n'est pas dans l'archive.
- **Étape 9 :** le bloc `DO $tp3$ … DELETE FROM ventes.lignes_commande` a été exécuté dans `nova_services_incident` après le contrôle de `current_database()`. Il reste 0 ligne de commande et 5 commandes.
- **Heure de l'incident : 30/11/2026 à 14:43 (relevée à 14:43:29 CET).** Preuve : `07_incident.txt`, qui montre aussi que `nova_services` est intacte (6 lignes de commande).

## 7. Restauration et vérifications (étapes 10 à 12)

**Restauration mesurée** (preuve : `08_restauration_mesuree.txt`) :
```
backups/nova_services_20261130_144031.dump: OK
Restauration terminée en 0 secondes.
(mesure fine : 0.27 s)
```

**Base contrôlée : `nova_services_restauree`** (contrôles faits dans pgAdmin, captures `tp3_04` à `tp3_06`)

| Contrôle | Référence (avant sauvegarde) | Base restaurée | Conforme |
|---|---|---|---|
| clients | 6 | 6 | ✅ |
| produits | 5 | 5 | ✅ |
| commandes | 5 | 5 | ✅ |
| lignes_commande | 6 | 6 (0 dans la copie incident) | ✅ |
| Montant total | 484,20 | 484,20 | ✅ |
| Montants par commande | 99,70 / 189,90 / 114,80 / 79,80 / 0 | identiques | ✅ |
| Lignes sans commande | — | 0 | ✅ |
| Lignes sans produit | — | 0 | ✅ |
| Client ajouté après la sauvegarde | absent | 0 ligne | ✅ (attendu) |

`ANALYZE` a été exécuté sur la base restaurée.

**Permissions (étape 12.1)** :

| Alice lecture | Alice insertion | Application stock | Application prix |
|---|---|---|---|
| true | false | true | false |

**Connexion réelle d'Alice sur la base restaurée (étape 12.2)** : connexion pgAdmin « Nova — Alice », Query Tool ouvert sur `nova_services_restauree` (captures `tp3_07_alice_restauree_lecture.jpg` et `tp3_08_alice_restauree_ecriture_refusee.jpg`)
- `current_database = nova_services_restauree`, `current_user = alice_analyste`.
- `SELECT COUNT(*) FROM ventes.clients` renvoie **6**, la lecture est autorisée.
- `UPDATE ventes.produits SET stock = stock + 1 WHERE nom = 'Clavier'` renvoie **`ERROR: permission denied for table produits`**, l'écriture est refusée.

![tp3_07_alice_restauree_lecture](captures/tp3_07_alice_restauree_lecture.jpg)
*tp3_07 — alice restauree lecture*

![tp3_08_alice_restauree_ecriture_refusee](captures/tp3_08_alice_restauree_ecriture_refusee.jpg)
*tp3_08 — alice restauree ecriture refusee*

### Captures pgAdmin (Query Tool, compte `nova_admin` sauf mention)

| Preuve | Base | Capture |
|---|---|---|
| Comptages de référence : 6 / 5 / 5 / 6, montant total 484,20 | `nova_services` | `captures/tp3_01_reference_comptages.jpg` |
| Montant par commande de référence | `nova_services` | `captures/tp3_02_reference_montants.jpg` |
| Incident : 0 ligne de commande restante, client postérieur présent | `nova_services_incident` | `captures/tp3_03_incident_suppression.jpg` |
| Comptages après restauration, identiques à la référence | `nova_services_restauree` | `captures/tp3_04_restauree_comptages.jpg` |
| Montants par commande après restauration, identiques | `nova_services_restauree` | `captures/tp3_05_restauree_montants.jpg` |
| Aucune ligne orpheline, client postérieur absent, permissions conservées | `nova_services_restauree` | `captures/tp3_06_restauree_coherence_permissions.jpg` |
| Alice : lecture autorisée (6 clients), compte `alice_analyste` | `nova_services_restauree` | `captures/tp3_07_alice_restauree_lecture.jpg` |
| Alice : écriture refusée (`permission denied for table produits`) | `nova_services_restauree` | `captures/tp3_08_alice_restauree_ecriture_refusee.jpg` |
| Sauvegarde graphique (bonus) | `nova_services` | `captures/tp3_bonus_backup_pgadmin.jpg` |

![tp3_03_incident_suppression](captures/tp3_03_incident_suppression.jpg)
*Incident : 0 ligne de commande restante, client postérieur présent (tp3_03 — incident suppression)*

![tp3_04_restauree_comptages](captures/tp3_04_restauree_comptages.jpg)
*Comptages après restauration, identiques à la référence (tp3_04 — restauree comptages)*

![tp3_05_restauree_montants](captures/tp3_05_restauree_montants.jpg)
*Montants par commande après restauration, identiques (tp3_05 — restauree montants)*

![tp3_06_restauree_coherence_permissions](captures/tp3_06_restauree_coherence_permissions.jpg)
*Aucune ligne orpheline, client postérieur absent, permissions conservées (tp3_06 — restauree coherence permissions)*

![tp3_bonus_backup_pgadmin](captures/tp3_bonus_backup_pgadmin.jpg)
*Sauvegarde graphique (bonus) (tp3_bonus — backup pgadmin)*

## 8. Tableau de compte rendu

| Contrôle | Résultat |
|---|---|
| Sauvegarde utilisée | `backups/nova_services_20261130_144031.dump` (sha256 OK) |
| Heure de l'incident | 30/11/2026, 14:43 (relevée à 14:43:29 CET) |
| Durée de pg_restore | 0 s affichée (0,27 s en mesure fine) |
| Heure de fin des vérifications | 14:45:51 CET |
| Nombres de lignes conformes | **Oui** |
| Montants conformes | **Oui** |
| Permissions conformes | **Oui** |
| Données postérieures absentes ? Lesquelles | **Oui** : le client `apres-sauvegarde-tp3@example.com` (ajouté à 14:42, après la sauvegarde de 14:40:31) |
| Objectif de reprise de 30 minutes atteint dans l'exercice | **Oui** : environ 2 min 30 entre l'incident (14:43) et la fin des vérifications (14:45:51) |

> Limite du laboratoire : aucune application web n'est déployée. Les requêtes métier et les connexions servent à tester la reprise de la base, pas une reprise applicative complète.

## 9. Procédure de reprise (une page)

**Objet :** remettre en service la base `nova_services` à partir d'une sauvegarde logique `pg_dump` après une perte ou une corruption de données.
**Prérequis :** accès administrateur (`nova_admin`), accès au dossier `backups/` et à la copie externe, terminal dans le dossier `nova-services-db`.

1. **Identifier l'incident et son périmètre.** Noter l'heure, la base, les tables touchées, l'opération en cause (exemple : `DELETE` sans filtre sur `lignes_commande`) et le compte utilisé. Comparer avec l'état de référence (nombres de lignes, montants).
2. **Suspendre les écritures si nécessaire.** Arrêter l'application ou retirer temporairement les droits d'écriture (`REVOKE … FROM nova_application`, `ALTER ROLE nova_app NOLOGIN`), pour ne pas aggraver l'incident ni écrire dans une base qu'on va remplacer.
3. **Choisir une sauvegarde exploitable.** Prendre la plus récente antérieure à l'incident (`ls -lh backups/`). Évaluer la perte : tout ce qui a été écrit entre l'heure de la sauvegarde et l'incident sera absent.
4. **Vérifier le fichier et les dépendances.**
   - `sha256sum -c <archive>.sha256` doit renvoyer OK.
   - `docker compose exec -T postgres pg_restore --list < <archive>` permet de vérifier la présence du schéma, des données, des contraintes et des ACL.
   - Les rôles doivent exister sur le serveur cible (`SELECT rolname FROM pg_roles`). Sinon, importer `globals_<date>.sql` puis redéfinir les mots de passe de façon sécurisée.
   - La version de `pg_restore` doit être supérieure ou égale à celle de `pg_dump`. Vérifier aussi la configuration (`compose.yaml`, `.env`).
5. **Préparer la base de destination.** Toujours restaurer dans une **nouvelle base vide**, jamais par-dessus la base sinistrée qu'on veut garder pour analyse :
   `CREATE DATABASE nova_services_restauree WITH OWNER = nova_admin TEMPLATE = template0;` (seule, en Auto-commit), puis `REVOKE ALL … FROM PUBLIC` et `GRANT CONNECT … TO nova_lecture, nova_application`.
6. **Restaurer.**
   `docker compose exec -T postgres pg_restore -U nova_admin --dbname=nova_services_restauree --clean --if-exists --single-transaction --exit-on-error < <archive>`. Contrôler le code retour (il doit valoir 0) et noter la durée.
7. **Vérifier données, contraintes et permissions.** Comparer les nombres de lignes et les montants avec l'état de référence. Vérifier qu'aucune ligne n'est orpheline (lignes sans commande ou sans produit = 0). Vérifier les droits avec `has_table_privilege` / `has_column_privilege`. Lancer `ANALYZE`.
8. **Tester les fonctions métier.** Ouvrir de vraies connexions : Alice doit pouvoir lire et se voir refuser l'écriture ; l'application doit pouvoir insérer un client ou une commande et modifier le stock et le statut (dans une transaction annulée par `ROLLBACK`), mais pas le prix.
9. **Faire valider la reprise.** Présenter les résultats au responsable métier, avec la liste des données perdues (postérieures à la sauvegarde). Étudier si on peut les récupérer depuis la base sinistrée, comme le client présent seulement dans la copie incident.
10. **Reconfigurer l'application et surveiller.** Pointer l'application sur la base restaurée (ou la renommer `nova_services` après avoir renommé l'ancienne), rétablir les droits d'écriture, puis surveiller les journaux et les erreurs. Refaire tout de suite une sauvegarde complète et documenter l'incident (cause, durée, perte, actions correctives).

## 10. Limites de la méthode

**Une sauvegarde faite à 8 h permet-elle, à elle seule, de revenir exactement à 10 h 29 avant une erreur survenue à 10 h 30 ?**
Non. Elle redonne l'état de 8 h ; les modifications faites entre 8 h et 10 h 29 sont perdues. Pour revenir à 10 h 29, il faut du **PITR** (Point-in-Time Recovery) : une sauvegarde physique de base (`pg_basebackup`) antérieure à 10 h 29, plus l'archivage continu des journaux WAL jusqu'à 10 h 29. Un export `pg_dump` ne peut pas servir de point de départ au rejeu des WAL.

## 11. Bonus — sauvegarde graphique pgAdmin

Dans pgAdmin : clic droit sur `nova_services`, puis **Backup…**, format **Custom**, fichier `nova_services_pgadmin_tp3.dump`, puis **Backup**. Dans *Processes*, le statut est **Finished** en 0,13 s (capture : `captures/tp3_bonus_backup_pgadmin.jpg`).

Le fichier a été écrit **dans le conteneur pgAdmin** (`/var/lib/pgadmin/storage/admin_nova.example.com/nova_services_pgadmin_tp3.dump`), et non dans `backups/` sur l'ordinateur (preuve : `11_bonus_backup_pgadmin.txt`).

**Pourquoi faut-il savoir précisément où se trouve le fichier avant de considérer la sauvegarde comme protégée ?**
On ne peut pas protéger, copier hors site, surveiller ni restaurer un fichier qu'on ne sait pas localiser. Ici, la sauvegarde est dans le volume `pgadmin_data` : si ce volume ou la machine disparaît, la sauvegarde disparaît avec. Elle n'est pas non plus couverte par les droits `700` et la copie externe prévus pour `backups/`.

## 12. Questions de compréhension

1. **Pourquoi un volume Docker ne constitue-t-il pas une sauvegarde ?**
   Le volume ne fait que conserver les données quand on recrée le conteneur. C'est la même copie, vivante : un `DELETE`, un `DROP` ou une corruption s'y appliquent immédiatement. Il n'y a ni état antérieur ni copie indépendante, et la perte du disque ou de l'hôte emporte le volume.
2. **Différence entre RPO et RTO ?**
   Le RPO est la quantité maximale de données qu'on accepte de perdre, exprimée en durée : il dépend de la fréquence des sauvegardes. Le RTO est le délai maximal pour rétablir le service : il dépend de la rapidité de toute la procédure de reprise.
3. **À quoi servent pg_dump et pg_restore ?**
   `pg_dump` exporte une base de façon cohérente (structure, données, ACL), même quand elle est en cours d'utilisation, sous forme de sauvegarde logique. `pg_restore` relit une archive non texte (custom, directory, tar) pour reconstruire tout ou partie des objets dans une base. Il permet aussi d'en lister le contenu (`--list`).
4. **Pourquoi vérifier le code de retour d'une commande ?**
   Une commande peut échouer en laissant un fichier vide ou tronqué, ou une restauration partielle, sans message évident. Le code retour (`$?`, `if … then`) est le seul indicateur fiable pour enchaîner : on ne renomme le `.partial` qu'en cas de succès, et on ne valide pas une restauration qui a renvoyé autre chose que 0.
5. **Une empreinte SHA-256 prouve-t-elle qu'une base sera exploitable ?**
   Non. Elle prouve seulement que le fichier n'a pas changé depuis le calcul de l'empreinte. Si la sauvegarde était incomplète, mal ciblée ou incompatible au départ, l'empreinte sera « OK » quand même. Seul un test de restauration suivi de contrôles le prouve.
6. **Pourquoi exporter les rôles séparément ?**
   Les rôles sont des objets globaux de l'instance, pas de la base : `pg_dump` ne les crée pas. Or l'archive contient des ACL et des propriétaires qui référencent `nova_admin`, `nova_lecture` et `nova_application`. Sur un serveur neuf sans ces rôles, la restauration échoue (`role … does not exist`) ou perd les permissions.
7. **Pourquoi les mots de passe ont-ils été exclus de l'export pédagogique ?**
   Pour ne pas diffuser d'empreintes de mots de passe, qu'on pourrait attaquer hors ligne, dans un fichier destiné à être copié et rendu. Sur un serveur reconstruit, on redéfinit les secrets de façon sécurisée, depuis un coffre-fort de secrets par exemple.
8. **Pourquoi le client ajouté après la sauvegarde est-il absent de la base restaurée ?**
   L'archive est une photo de la base à 14:40:31. Le client a été inséré à 14:42, après cette photo et seulement dans la copie incident. La restauration ne peut redonner que ce que contient l'archive.
9. **Pourquoi vérifier les permissions après la restauration ?**
   Une restauration incomplète (option `--no-acl`, rôles absents, base créée sans `REVOKE`/`GRANT CONNECT`) peut donner une base dont les données sont justes mais les accès faux : trop ouverts (PUBLIC) ou bloquants pour l'application. La reprise n'est valide que si la sécurité du TP2 est aussi rétablie.
10. **Pourquoi la durée de pg_restore n'est-elle qu'une partie du délai de reprise ?**
    Le RTO couvre toute la chaîne : détection et diagnostic, suspension des écritures, choix et vérification de l'archive, préparation de la base, restauration, contrôles, tests métier, validation, bascule de l'application. Ici, `pg_restore` a pris 0,27 s sur environ 2 min 30 de reprise totale.
11. **Que faudrait-il ajouter pour restaurer à un instant précis ?**
    Du PITR : une sauvegarde physique de base (`pg_basebackup`) et l'archivage continu des WAL (`archive_mode = on`, `archive_command` ou `pg_receivewal`), puis une restauration avec `recovery_target_time` fixé à l'instant voulu.
12. **Pourquoi une sauvegarde située uniquement sur le même ordinateur reste-t-elle insuffisante ?**
    Elle partage le même point de défaillance que la base : panne disque, vol, incendie, rançongiciel ou erreur de manipulation sur la machine détruisent l'original et la sauvegarde en même temps. Il faut au moins une copie indépendante, hors machine et idéalement hors site (règle 3-2-1).

## 13. État en fin de TP

- `nova_services` est **inchangée** (6/5/5/6, montant 484,20) et conservée pour les prochains TP.
- `nova_services_incident` (copie sinistrée) et `nova_services_restauree` (base reconstruite) sont toujours présentes sur l'instance.
- L'archive, son empreinte et l'export des rôles sont dans `backups/` (ignoré par Git, droits restreints).
- Pour arrêter l'environnement en conservant les données : `docker compose stop`.
