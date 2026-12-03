# Nova Services — Administration PostgreSQL (TP1 à TP5)

Travaux pratiques d'administration PostgreSQL réalisés sur la base fictive `nova_services` de l'entreprise Nova Services.
Environnement : **PostgreSQL 17** et **pgAdmin 4** sous Docker Compose. Tout le SQL a été exécuté dans le **Query Tool de pgAdmin**, et chaque étape est prouvée par une capture.

| TP | Sujet | Compte rendu |
|---|---|---|
| 1 | Découvrir PostgreSQL et administrer une première base | [TP1-decouvrir-postgresql](TP1-decouvrir-postgresql/README.md) |
| 2 | Sécuriser les accès avec les rôles et les permissions | [TP2-roles-et-permissions](TP2-roles-et-permissions/README.md) |
| 3 | Sauvegarder, restaurer et préparer la reprise | [TP3-sauvegarde-et-restauration](TP3-sauvegarde-et-restauration/README.md) |
| 4 | Optimiser les requêtes et organiser le stockage | [TP4-optimisation-et-stockage](TP4-optimisation-et-stockage/README.md) |
| 5 | Superviser PostgreSQL et traiter un incident | [TP5-supervision-et-incident](TP5-supervision-et-incident/README.md) |

## Arborescence

```
.
├── README.md
├── compose.yaml              # PostgreSQL 17 + pgAdmin 4 (port 127.0.0.1:8085)
├── .env.example              # variables attendues, sans valeurs réelles
└── TPx-…/
    ├── README.md             # compte rendu du TP
    ├── sql/                  # scripts SQL livrés (sans mot de passe)
    ├── captures/             # captures pgAdmin (tpx_NN_….jpg)
    └── preuves/              # sorties terminal (Docker, pg_dump, journaux…)
```

Le TP3 et le TP4 n'ont pas de dossier `sql/` : leurs requêtes figurent directement dans le compte rendu. Le TP2 n'a pas de dossier `preuves/` : toutes ses preuves sont des captures pgAdmin.

## Lancer l'environnement

```bash
cp .env.example .env      # puis définir des mots de passe solides
chmod 600 .env
docker compose up -d
```

pgAdmin est accessible sur http://127.0.0.1:8085. Le serveur PostgreSQL y est enregistré avec l'hôte `postgres` et le port `5432`.

Ordre des scripts :
1. `TP1-…/sql/01_structure.sql`
2. `TP1-…/sql/02_donnees.sql`
3. `TP2-…/sql/04_roles_permissions.sql` (les mots de passe des comptes se définissent séparément)
4. `TP5-…/sql/05_supervision.sql`

## Sécurité

- Les énoncés PDF des TP (documents de l'école) ne sont pas inclus.
- `.env`, les sauvegardes (`backups/`, `*.dump`) et les volumes Docker **ne sont pas versionnés** (voir `.gitignore`).
- Aucun mot de passe n'apparaît dans les scripts, les comptes rendus ou les preuves.
- Les sauvegardes du TP3 sont produites localement dans `backups/` (droits `700`, fichiers en `600`).
