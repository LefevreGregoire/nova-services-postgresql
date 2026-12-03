# TP3 : Sauvegarder, restaurer et préparer la reprise d'une base PostgreSQL

## Objectif

Le but de ce TP est de sauvegarder la base `nova_services`, de simuler un incident sur une copie, puis de restaurer les données dans une nouvelle base et de vérifier que tout est revenu : données, contraintes et permissions du TP2. À la fin, j'ai rédigé une procédure de reprise.

Les requêtes SQL ont été faites dans pgAdmin. Le terminal m'a servi pour `pg_dump`, `pg_restore`, `sha256sum` et `pg_dumpall`, dont les sorties sont dans `preuves/`. Les fichiers de sauvegarde sont dans le dossier `backups/`. Ce dossier n'est pas versionné et ses droits sont limités à mon utilisateur.

## Étape 1 : stratégie de sauvegarde

L'entreprise accepte de perdre au maximum 24 h de données (RPO) et veut pouvoir repartir en moins de 30 minutes (RTO). Je propose la stratégie suivante.

| Élément | Choix |
|---|---|
| Méthode | sauvegarde logique complète avec `pg_dump`, format custom |
| Fréquence | toutes les 12 h, pour garder de la marge sur le RPO |
| Rôles | export avec `pg_dumpall --globals-only` à chaque changement de compte |
| Conservation | 7 jours |
| Stockage | une copie locale et une copie sur une autre machine |
| Protection | dossier en accès restreint, chiffrement pour la copie distante |
| Surveillance | alerte si une sauvegarde échoue ou a plus de 12 h |
| Tests | restauration régulière |

Si deux sauvegardes de suite échouent, la dernière sauvegarde valide a plus de 24 h et le RPO n'est plus respecté. La fréquence seule ne suffit donc pas : il faut être alerté dès le premier échec.

## Étapes 2 et 3 : vérification de l'environnement et état de référence

J'ai vérifié que j'étais connecté à `nova_services` avec `nova_admin` et que les rôles du TP2 existaient. Avant la sauvegarde, j'ai relevé l'état de la base pour pouvoir comparer après la restauration.

| Table | Lignes |
|---|---|
| clients | 6 |
| produits | 5 |
| commandes | 5 |
| lignes_commande | 6 |

Le montant total des lignes de commande est de 484,20.

![État de référence](captures/tp3_01_reference_comptages.jpg)

| Commande | Client | Montant |
|---|---|---|
| 1 | Alice Martin | 99,70 |
| 2 | Bob Bernard | 189,90 |
| 3 | Alice Martin | 114,80 |
| 4 | Charlie Robert | 79,80 |
| 5 | Farid Moreau | 0 |

![Montant de chaque commande](captures/tp3_02_reference_montants.jpg)

## Étapes 4 à 6 : sauvegarde

Voici les commandes utilisées. Le fichier est d'abord écrit avec l'extension `.partial` et n'est renommé que si `pg_dump` a réussi.

```bash
umask 077
mkdir -p backups
chmod 700 backups

TP3_DATE=$(date +%Y%m%d_%H%M%S)
TP3_BACKUP="backups/nova_services_${TP3_DATE}.dump"
if docker compose exec -T postgres pg_dump -U nova_admin -d nova_services --format=custom \
     > "${TP3_BACKUP}.partial"
then mv "${TP3_BACKUP}.partial" "$TP3_BACKUP"
else echo "Échec de la sauvegarde"; fi

docker compose exec -T postgres pg_restore --list < "$TP3_BACKUP"
sha256sum "$TP3_BACKUP" > "${TP3_BACKUP}.sha256"
sha256sum -c "${TP3_BACKUP}.sha256"

docker compose exec -T postgres pg_dumpall -U nova_admin --globals-only --no-role-passwords \
     > "backups/globals_${TP3_DATE}.sql"
```

Résultats :
- le fichier `nova_services_20261130_144031.dump` fait 11 Ko (`preuves/02_sauvegarde.txt`) ;
- `pg_restore --list` montre le schéma, les tables, les données, les contraintes et les droits (`preuves/03_contenu_archive.txt`) ;
- le contrôle de l'empreinte SHA-256 renvoie `backups/nova_services_20261130_144031.dump: OK` (`preuves/04_empreinte.txt`) ;
- l'export des rôles contient les 5 rôles et leurs appartenances, sans mot de passe (`preuves/05_export_roles.txt`).

## Étapes 7 à 9 : copie et simulation d'incident

Pour ne pas toucher à la vraie base, j'ai créé une base `nova_services_incident` dans pgAdmin. `CREATE DATABASE` doit être lancé seul, en auto-commit.

```sql
CREATE DATABASE nova_services_incident WITH OWNER = nova_admin TEMPLATE = template0;
REVOKE ALL PRIVILEGES ON DATABASE nova_services_incident FROM PUBLIC;
GRANT CONNECT ON DATABASE nova_services_incident TO nova_lecture, nova_application;
```

J'y ai ensuite restauré la sauvegarde :

```bash
docker compose exec -T postgres pg_restore -U nova_admin --dbname=nova_services_incident \
     --single-transaction --exit-on-error < "$TP3_BACKUP"
```

Le code de retour vaut 0 (`preuves/06_restauration_copie_incident.txt`). Les contrôles de l'étape 3 donnent les mêmes résultats que sur la base d'origine.

Dans cette copie, j'ai ajouté un client « Client apres sauvegarde ». Ce client ne pourra pas être récupéré, puisqu'il a été créé après la sauvegarde.

J'ai ensuite simulé l'incident : la suppression de toutes les lignes de commande de la copie, à 14:43. Il ne reste plus aucune ligne de commande, alors que la base `nova_services` n'a pas été touchée (`preuves/07_incident.txt`).

![Copie après l'incident](captures/tp3_03_incident_suppression.jpg)

## Étapes 10 et 11 : restauration et vérification

J'ai créé une nouvelle base vide, `nova_services_restauree`, de la même façon que la copie incident, puis j'y ai restauré la sauvegarde en mesurant la durée :

```bash
TP3_RESTORE_DEBUT=$(date +%s)
if docker compose exec -T postgres pg_restore -U nova_admin --dbname=nova_services_restauree \
     --clean --if-exists --single-transaction --exit-on-error < "$TP3_BACKUP"
then TP3_RESTORE_FIN=$(date +%s)
     echo "Restauration terminée en $((TP3_RESTORE_FIN - TP3_RESTORE_DEBUT)) secondes"
else echo "Échec de la restauration"; fi
```

La restauration a pris moins d'une seconde (`preuves/08_restauration_mesuree.txt`).

L'option `--clean --if-exists` supprime puis recrée les objets dans la base cible, ce qui écrase leurs données. Ici la base `nova_services_restauree` venait d'être créée et était vide, donc ça n'a rien effacé. C'est une raison de plus pour toujours restaurer dans une base distincte et jamais dans `nova_services` directement.

J'ai ensuite refait les contrôles de l'étape 3 sur la base restaurée.

| Contrôle | Référence | Base restaurée |
|---|---|---|
| clients | 6 | 6 |
| produits | 5 | 5 |
| commandes | 5 | 5 |
| lignes_commande | 6 | 6 |
| Montant total | 484,20 | 484,20 |
| Lignes de commande orphelines | - | 0 |
| Client ajouté après la sauvegarde | absent | absent |

![Comptages après restauration](captures/tp3_04_restauree_comptages.jpg)

Les montants par commande sont identiques à la référence.

![Montants après restauration](captures/tp3_05_restauree_montants.jpg)

J'ai terminé par un `ANALYZE` pour mettre à jour les statistiques.

## Étape 12 : permissions du TP2

Les droits ont bien été restaurés avec la base : Alice peut lire mais pas insérer, et l'application peut modifier le stock mais pas le prix. La même requête vérifie aussi qu'il n'y a aucune ligne orpheline et que le client ajouté après la sauvegarde est absent.

| Alice lecture | Alice insertion | Application stock | Application prix |
|---|---|---|---|
| true | false | true | false |

![Cohérence et permissions de la base restaurée](captures/tp3_06_restauree_coherence_permissions.jpg)

J'ai aussi testé avec une vraie connexion d'Alice sur la base restaurée. La lecture fonctionne : elle voit les 6 clients.

![Lecture autorisée pour Alice sur la base restaurée](captures/tp3_07_alice_restauree_lecture.jpg)

La modification du stock est refusée avec `permission denied for table produits`.

![Écriture refusée pour Alice sur la base restaurée](captures/tp3_08_alice_restauree_ecriture_refusee.jpg)

## Tableau de compte rendu

| Contrôle | Résultat |
|---|---|
| Sauvegarde utilisée | `nova_services_20261130_144031.dump`, empreinte OK |
| Heure de l'incident | 14:43 |
| Durée de `pg_restore` | moins d'une seconde |
| Fin des vérifications | 14:45 |
| Nombres de lignes conformes | oui |
| Montants conformes | oui |
| Permissions conformes | oui |
| Données postérieures absentes | oui, le client ajouté après la sauvegarde |
| Objectif de 30 minutes atteint | oui, moins de 3 minutes entre l'incident et la fin des vérifications |

Il n'y a pas d'application déployée dans ce TP. Le test porte donc sur la reprise de la base seulement.

## Étape 13 : procédure de reprise

Objectif : remettre en service la base `nova_services` à partir d'une sauvegarde `pg_dump` après une perte de données.

1. Identifier l'incident : l'heure, la base et les tables touchées, l'opération en cause. Comparer avec l'état de référence.
2. Arrêter les écritures, en coupant l'application ou en retirant temporairement les droits du compte `nova_app`.
3. Choisir la dernière sauvegarde faite avant l'incident. Tout ce qui a été écrit après cette sauvegarde sera perdu.
4. Vérifier le fichier avec `sha256sum -c` et son contenu avec `pg_restore --list`. Vérifier que les rôles existent sur le serveur, sinon importer le fichier `globals` et redéfinir les mots de passe.
5. Créer une nouvelle base vide. Ne pas restaurer par-dessus la base abîmée, qu'on garde pour l'analyse.
6. Restaurer avec `pg_restore --single-transaction --exit-on-error` et vérifier que le code de retour vaut 0.
7. Contrôler les nombres de lignes, les montants, l'absence de lignes orphelines et les permissions. Lancer `ANALYZE`.
8. Tester avec les vrais comptes : Alice doit pouvoir lire mais pas écrire, et l'application doit pouvoir enregistrer une commande.
9. Faire valider la reprise par le responsable, avec la liste des données perdues.
10. Rebrancher l'application sur la base restaurée, surveiller les erreurs, refaire une sauvegarde complète et documenter l'incident.

## Limites de la méthode

Une sauvegarde faite à 8 h ne permet pas de revenir à 10 h 29 si l'erreur a eu lieu à 10 h 30 : on retrouve l'état de 8 h et on perd tout ce qui a été fait entre-temps. Pour revenir à un instant précis, il faut une sauvegarde physique avec `pg_basebackup` faite avant 10 h 29, une suite continue de journaux WAL archivés qui couvre la période, et une cible de récupération (10 h 29). C'est ce qu'on appelle le PITR. Un fichier `pg_dump` ne peut pas servir de point de départ à ce type de restauration.

La réplication ne remplace pas non plus une sauvegarde : une suppression faite par erreur sur le serveur principal est aussi copiée sur la réplique.

## Bonus : sauvegarde avec pgAdmin

J'ai fait une sauvegarde avec l'outil Backup de pgAdmin, au format Custom. Elle s'est terminée sans erreur.

![Sauvegarde avec pgAdmin](captures/tp3_bonus_backup_pgadmin.jpg)

Le fichier n'a pas été créé sur mon ordinateur mais dans le conteneur pgAdmin, dans son volume (`preuves/11_bonus_backup_pgadmin.txt`). Il faut savoir où se trouve une sauvegarde pour pouvoir la copier ailleurs et la protéger. Ici, si le volume de pgAdmin est supprimé, la sauvegarde disparaît avec lui.

## Questions de compréhension

1. Pourquoi un volume Docker n'est pas une sauvegarde : il garde les données quand on recrée le conteneur, mais c'est la même copie. Une suppression ou une panne du disque la touche directement.
2. Différence entre RPO et RTO : le RPO est la quantité de données qu'on accepte de perdre, le RTO est le temps maximum pour remettre le service en route.
3. Rôle de `pg_dump` et `pg_restore` : `pg_dump` exporte une base de façon cohérente, même pendant son utilisation. `pg_restore` relit l'archive pour recréer les objets dans une base.
4. Pourquoi vérifier le code de retour : une commande peut échouer en laissant un fichier vide ou une restauration incomplète. Le code de retour permet de ne pas continuer sur un échec.
5. Une empreinte SHA-256 prouve-t-elle que la base sera utilisable ? Non. Elle prouve seulement que le fichier n'a pas changé. Seul un test de restauration le prouve.
6. Pourquoi exporter les rôles à part : les rôles appartiennent à l'instance et pas à la base, donc `pg_dump` ne les sauvegarde pas. Sans eux, les droits ne peuvent pas être restaurés.
7. Pourquoi exclure les mots de passe de l'export : pour ne pas diffuser leurs empreintes dans un fichier qui va être copié. On les redéfinit lors d'une reconstruction.
8. Pourquoi le client ajouté après la sauvegarde est absent : la sauvegarde contient l'état de la base au moment où elle a été faite. Ce client a été créé après.
9. Pourquoi vérifier les permissions après la restauration : les données peuvent être correctes avec des droits faux, par exemple trop ouverts. La reprise n'est valide que si la sécurité est aussi rétablie.
10. Pourquoi la durée de `pg_restore` n'est qu'une partie du délai de reprise : il faut aussi détecter l'incident, choisir la sauvegarde, vérifier les données et rebrancher l'application. Ici la restauration a pris moins d'une seconde sur moins de 3 minutes au total.
11. Que faudrait-il pour restaurer à un instant précis : une sauvegarde physique et l'archivage continu des WAL, donc du PITR.
12. Pourquoi une sauvegarde sur le même ordinateur ne suffit pas : une panne ou un vol de la machine fait perdre la base et sa sauvegarde en même temps. Il faut au moins une copie sur une autre machine.

## Difficultés rencontrées

La commande `CREATE DATABASE` ne peut pas s'exécuter dans une transaction. Dans pgAdmin, j'ai dû la lancer seule, avec l'auto-commit activé.

Pour le bonus, le fichier de sauvegarde de pgAdmin n'était pas dans le dossier `backups/`. Il a été créé dans le conteneur pgAdmin, et il a fallu aller le chercher dans son volume.

## État en fin de TP

La base `nova_services` n'a pas été modifiée et sert pour les TP suivants. Les bases `nova_services_incident` et `nova_services_restauree` sont toujours présentes. La sauvegarde, son empreinte et l'export des rôles sont dans `backups/`.
