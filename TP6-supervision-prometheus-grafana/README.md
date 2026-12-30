# TP6 : Superviser Nova Services avec Prometheus et Grafana

## Objectif

Le but de ce TP est de mettre en place une vraie plateforme de supervision pour PostgreSQL. Dans le TP5, j'avais observé les sessions et les blocages avec des requêtes SQL lancées à la main. Ici, les métriques sont collectées en continu : postgres-exporter interroge PostgreSQL, Prometheus stocke les métriques et évalue les alertes, et Grafana les affiche dans un dashboard. J'ai ensuite simulé une charge, déclenché une alerte et vérifié le retour à la normale.

| Composant | Rôle |
|---|---|
| PostgreSQL | héberge la base `nova_services` |
| postgres-exporter | interroge PostgreSQL et expose ses métriques sur le port 9187 |
| Prometheus | collecte les métriques toutes les 15 secondes et évalue les règles d'alerte |
| Grafana | affiche les métriques dans des dashboards |
| `docker stats` | affiche le CPU et la mémoire du conteneur PostgreSQL |

Fichiers du TP :
- `../compose.monitoring.yml` : services de supervision. Il est à la racine du dépôt, à côté de `compose.yaml`, car les deux fichiers sont combinés par Compose ;
- `../monitoring/prometheus.yml` : configuration des collectes ;
- `../monitoring/alerts.yml` : règles d'alerte ;
- `../monitoring/charge.sql` : requête de simulation de charge ;
- `sql/06_compte_exporter.sql` : création du compte de supervision `nova_exporter`, sans mot de passe ;
- `dashboards/nova-services-supervision-postgresql.json` : export du dashboard manuel ;
- `dashboards/nova-services-postgresql-detaille.json` : export du dashboard importé et adapté (bonus) ;
- `captures/` : captures du terminal (`.png`), de Prometheus et de Grafana (`.jpg`) ;
- `preuves/` : relevés de la charge, de l'alerte, de l'attente de verrou et de l'arrêt des services.

Le sujet utilise `docker compose -f compose.yml` et `docker-compose.yml`. Dans mon projet, le fichier principal s'appelle `compose.yaml`, donc j'ai adapté les commandes. Les heures des journaux et des preuves sont en UTC, comme sur le serveur. L'invite de mon terminal et les axes de Grafana affichent l'heure locale, qui a une heure d'avance.

Les étapes 1 à 3 du sujet présentent le contexte, les objectifs et l'architecture. Elles ne demandent aucune manipulation, c'est pourquoi le compte rendu commence à l'étape 4.

## Étape 4 : prérequis

PostgreSQL et pgAdmin tournent depuis les TP précédents, et `nova_admin` se connecte bien à `nova_services`.

![Prérequis : conteneurs et connexion](captures/tp6_01_prerequis.png)

## Étape 5 : préparer les fichiers

J'ai créé le dossier `monitoring/` à la racine du projet, au même niveau que `compose.yaml` et `compose.monitoring.yml`. Le fichier `.gitignore` contenait déjà `.env`, donc les mots de passe ne peuvent pas être versionnés par erreur.

## Étape 6 : compte de supervision et variables

J'ai créé un compte dédié à l'exporter. Le bloc `DO` ne crée le rôle que s'il n'existe pas, ce qui permet de relancer le script sans erreur.

```sql
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname = 'nova_exporter'
    ) THEN
        CREATE ROLE nova_exporter
            WITH LOGIN
            NOSUPERUSER
            NOCREATEDB
            NOCREATEROLE
            NOREPLICATION;
    END IF;
END
$$;

GRANT CONNECT ON DATABASE nova_services TO nova_exporter;

GRANT pg_monitor TO nova_exporter;

ALTER ROLE nova_exporter
SET search_path = pg_catalog;
```

Le script s'est exécuté sans erreur (`DO`, `GRANT`, `GRANT ROLE` puis `ALTER ROLE`). La commande `\drg nova_exporter` confirme que le compte est membre de `pg_monitor`. Ce rôle prédéfini donne accès aux vues de statistiques et aux paramètres du serveur sans être superutilisateur. Le compte reste quand même réservé à la supervision, car il voit l'activité de toutes les sessions.

Le `search_path` réduit à `pg_catalog` évite que le compte utilise par erreur un objet créé dans un autre schéma avec le même nom qu'une vue système.

J'ai défini le mot de passe avec `\password nova_exporter`, qui le demande deux fois sans l'afficher. Il n'apparaît donc dans aucun script ni dans l'historique.

![Mot de passe du compte nova_exporter](captures/tp6_02_mot_de_passe_exporter.png)

J'ai ensuite ajouté trois variables au `.env` existant, sans toucher à celles des TP précédents : `GRAFANA_ADMIN_USER`, `GRAFANA_ADMIN_PASSWORD` et `POSTGRES_EXPORTER_PASSWORD`. La dernière doit être identique au mot de passe défini avec `\password`, car modifier `.env` ne change pas le mot de passe du compte PostgreSQL. Le fichier `.env.example` du dépôt liste ces variables sans valeur réelle.

## Étape 7 : services de supervision

Le fichier `compose.monitoring.yml` ajoute trois services au projet :

```yaml
services:
  prometheus:
    image: prom/prometheus:v3.16.0
    restart: unless-stopped
    command:
      - "--config.file=/etc/prometheus/prometheus.yml"
      - "--storage.tsdb.path=/prometheus"
      - "--storage.tsdb.retention.time=3d"
      - "--storage.tsdb.retention.size=512MB"
    ports:
      - "127.0.0.1:9090:9090"
    volumes:
      - type: bind
        source: ./monitoring
        target: /etc/prometheus
        read_only: true
        bind:
          create_host_path: false
      - prometheus_data:/prometheus

  grafana:
    image: grafana/grafana:13.3.2
    restart: unless-stopped
    environment:
      GF_SECURITY_ADMIN_USER: "${GRAFANA_ADMIN_USER:?Variable manquante}"
      GF_SECURITY_ADMIN_PASSWORD: "${GRAFANA_ADMIN_PASSWORD:?Variable manquante}"
      GF_USERS_ALLOW_SIGN_UP: "false"
      GF_AUTH_ANONYMOUS_ENABLED: "false"
    ports:
      - "127.0.0.1:3000:3000"
    volumes:
      - grafana_data:/var/lib/grafana
    depends_on:
      - prometheus

  postgres-exporter:
    image: quay.io/prometheuscommunity/postgres-exporter:v0.21.1
    restart: unless-stopped
    command:
      - "--config.file="
      - "--datasource.uri=postgres:5432/nova_services?sslmode=disable"
    environment:
      DATA_SOURCE_USER: nova_exporter
      DATA_SOURCE_PASS: "${POSTGRES_EXPORTER_PASSWORD:?Variable manquante}"
    depends_on:
      postgres:
        condition: service_healthy

volumes:
  prometheus_data:
  grafana_data:
```

| Élément | Utilité |
|---|---|
| `127.0.0.1:9090` et `127.0.0.1:3000` | Prometheus et Grafana ne sont accessibles que depuis mon poste |
| `./monitoring` monté en lecture seule sur `/etc/prometheus` | Prometheus lit sa configuration sans pouvoir la modifier |
| `create_host_path: false` | Compose refuse de démarrer si le dossier `monitoring` n'existe pas, au lieu de créer un dossier vide |
| `prometheus_data` et `grafana_data` | les métriques et les dashboards survivent à un redémarrage |
| `retention.time=3d` et `retention.size=512MB` | Prometheus ne garde pas plus de 3 jours ni plus de 512 Mo |
| `${...:?Variable manquante}` | Compose s'arrête avec une erreur claire si une variable manque dans `.env` |
| `GF_USERS_ALLOW_SIGN_UP` et `GF_AUTH_ANONYMOUS_ENABLED` à `false` | personne ne peut créer de compte ni consulter Grafana sans se connecter |
| `postgres:5432` | nom du service PostgreSQL sur le réseau interne de Compose |
| `sslmode=disable` | réseau local du laboratoire, sans TLS |
| `condition: service_healthy` | l'exporter attend que le healthcheck de PostgreSQL soit bon |

Le mot de passe de l'exporter n'est pas dans le fichier : il est lu dans `.env` au démarrage.

## Étape 8 : configuration de Prometheus

```yaml
global:
  scrape_interval: 15s
  evaluation_interval: 15s

rule_files:
  - /etc/prometheus/alerts.yml

scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets:
          - prometheus:9090

  - job_name: postgres
    static_configs:
      - targets:
          - postgres-exporter:9187
        labels:
          release: nova-services
```

Prometheus collecte ses propres métriques (job `prometheus`) et celles de l'exporter (job `postgres`) toutes les 15 secondes, et il évalue les règles d'alerte au même rythme. Le label `release="nova-services"` est ajouté à toutes les métriques du job `postgres` pour identifier le laboratoire. Il sert aussi de filtre dans le dashboard importé en bonus.

## Étape 9 : règles d'alerte

```yaml
groups:
  - name: nova-postgresql
    rules:
      - alert: ExporterPostgreSQLIndisponible
        expr: up{job="postgres"} == 0
        for: 45s
        labels:
          severity: warning
        annotations:
          summary: "Collecte PostgreSQL interrompue"
          description: "Prometheus ne parvient plus à collecter postgres-exporter."

      - alert: PostgreSQLIndisponible
        expr: pg_up{job="postgres"} == 0
        for: 45s
        labels:
          severity: critical
        annotations:
          summary: "PostgreSQL inaccessible depuis l'exporter"
          description: "Vérifier PostgreSQL, le réseau et les identifiants du compte de supervision."
```

Les deux alertes surveillent deux pannes différentes :
- `up == 0` : Prometheus n'arrive pas à joindre l'exporter ;
- `pg_up == 0` : l'exporter répond, mais il n'arrive pas à se connecter à PostgreSQL.

Avec `for: 45s`, la condition doit rester vraie pendant 45 secondes avant que l'alerte se déclenche. Une collecte ratée de temps en temps ne crée donc pas de fausse alerte.

## Étape 10 : valider et démarrer

Le sujet propose une fonction Bash qui combine les deux fichiers Compose et charge `.env` explicitement :

```bash
dc() {
    docker compose \
        --env-file .env \
        -f compose.yaml \
        -f compose.monitoring.yml \
        "$@"
}
```

Mon terminal utilise fish, qui n'accepte pas cette syntaxe (`fish: Unknown command: dc`). J'ai défini l'équivalent en fish :

```fish
function dc; docker compose --env-file .env -f compose.yaml -f compose.monitoring.yml $argv; end
```

Avant de démarrer quoi que ce soit, j'ai vérifié la configuration. Les deux fichiers de configuration existent. `dc config --quiet` ne renvoie aucune erreur, donc toutes les variables nécessaires sont bien dans `.env`. `promtool` valide ensuite la configuration de Prometheus et trouve les 2 règles d'alerte.

![Validation de Compose et de Prometheus](captures/tp6_03_validation.png)

`promtool` est lancé dans un conteneur Prometheus temporaire (`--rm --no-deps`). C'est pour cela qu'il faut lui donner le chemin vu depuis le conteneur, `/etc/prometheus/prometheus.yml`, et pas le chemin de mon poste. Ce premier `dc run` a aussi créé les volumes `prometheus_data` et `grafana_data`.

`dc up -d prometheus grafana postgres-exporter` démarre les trois services. PostgreSQL était déjà démarré et healthy. `dc ps` montre les cinq conteneurs du projet.

![Démarrage des services](captures/tp6_04_demarrage.png)

Dans les journaux, l'exporter écoute sur le port 9187 puis indique `Established new database connection` vers `postgres:5432` en version 17.12. Prometheus charge `/etc/prometheus/prometheus.yml`, applique la rétention de 3 jours et 512 Mo, puis démarre le gestionnaire de règles. Il n'y a aucune erreur.

![Journaux de Prometheus et de l'exporter](captures/tp6_05_logs.png)

## Étape 11 : métriques dans Prometheus

Sur la page Target health, les deux cibles sont `UP`.

![Cibles Prometheus UP](captures/tp6_06_prometheus_cibles_up.jpg)

J'ai ensuite exécuté les trois requêtes du sujet :

![Requêtes up, pg_up et numbackends](captures/tp6_07_prometheus_requetes.jpg)

| Requête | Résultat | Signification |
|---|---|---|
| `up` | 1 pour les deux jobs | les deux collectes réussissent |
| `pg_up{job="postgres"}` | 1 | l'exporter se connecte à PostgreSQL |
| `pg_stat_database_numbackends{job="postgres", datname="nova_services"}` | 7 | 7 connexions ouvertes sur `nova_services` |

Labels repérés sur les métriques :

| Label | Valeur | Origine |
|---|---|---|
| `job` | `postgres` | nom du job dans `prometheus.yml` |
| `instance` | `postgres-exporter:9187` | adresse de la cible collectée |
| `release` | `nova-services` | label ajouté dans `prometheus.yml` |
| `datname` | `nova_services` | nom de la base, fourni par l'exporter |
| `datid` | `16389` | identifiant interne de la base, fourni par l'exporter |

Les 7 connexions ne sont pas toutes actives. D'après `pg_stat_activity`, 5 viennent des onglets pgAdmin restés ouverts depuis les TP précédents (`nova_admin`, `alice_analyste`, `nova_monitor` et deux fois `nova_app`), toutes `idle`. Les 2 autres sont celles de l'exporter : quand il est seul connecté à la base, la métrique vaut 2. Il garde une connexion ouverte et en utilise une deuxième pendant la collecte.

Avant de provoquer une panne, les deux règles d'alerte sont chargées et inactives :

![Règles d'alerte inactives](captures/tp6_08_alertes_inactives.jpg)

## Étape 12 : connecter Grafana à Prometheus

Je me suis connecté à Grafana avec le compte défini dans `.env`. J'ai ajouté une source de données Prometheus nommée `Prometheus Nova`, avec l'URL `http://prometheus:9090` et un intervalle de collecte de 15 s.

![Source de données Prometheus Nova](captures/tp6_09_grafana_source_prometheus.jpg)

Save & test affiche `Successfully queried the Prometheus API`.

![Test de la source de données réussi](captures/tp6_10_grafana_source_test_ok.jpg)

L'URL n'est pas `localhost:9090`, car la requête part du conteneur Grafana. Pour lui, `localhost` désigne son propre conteneur, où Prometheus ne tourne pas. Le nom `prometheus` est résolu par le DNS interne de Compose vers le bon conteneur.

## Étape 13 : dashboard manuel

J'ai créé le dashboard `Nova Services — Supervision PostgreSQL`, sur les 15 dernières minutes avec un rafraîchissement toutes les 10 secondes. Toutes les requêtes sont saisies en mode Code, avec la source `Prometheus Nova`.

| Panneau | Requête | Visualisation | Réglages |
|---|---|---|---|
| État de la collecte | `up{job="postgres"}` | Stat, Instant | 1 : « Collecte OK » en vert, 0 : « Collecte en échec » en rouge |
| Accès à PostgreSQL | `pg_up{job="postgres"}` | Stat, Instant | 1 : « Accessible » en vert, 0 : « Inaccessible » en rouge, « No data » si la métrique est absente |
| Interblocages sur 15 minutes | `increase(pg_stat_database_deadlocks{job="postgres", datname="nova_services"}[15m])` | Stat, Instant | unité Nombre, 2 décimales |
| Connexions à Nova Services | `pg_stat_database_numbackends{job="postgres", datname="nova_services"}` | Time series | unité Nombre |
| Transactions validées par seconde | `rate(pg_stat_database_xact_commit{job="postgres", datname="nova_services"}[2m])` | Time series | unité transactions/seconde |
| Transactions annulées par seconde | `rate(pg_stat_database_xact_rollback{job="postgres", datname="nova_services"}[2m])` | Time series | unité transactions/seconde |

![Dashboard manuel avec les six panneaux](captures/tp6_11_dashboard_manuel.jpg)

Au repos, il y a 7 connexions, environ 2,3 transactions validées par seconde et aucune transaction annulée. Ces 2,3 transactions par seconde viennent surtout des requêtes de l'exporter et des onglets pgAdmin, qui interrogent la base en permanence. Les graphiques de taux ne commencent que quelques minutes après le démarrage de Prometheus : `rate()` a besoin d'au moins deux collectes dans la fenêtre de 2 minutes.

Voici l'éditeur d'un panneau Time series, avec la requête en mode Code et la source `Prometheus Nova` :

![Éditeur du panneau en mode Code](captures/tp6_12_panneau_mode_code.jpg)

Et le panneau « État de la collecte », avec la requête en type Instant et les correspondances de valeurs :

![Correspondances de valeurs du panneau Stat](captures/tp6_13_panneau_stat_mappings.jpg)

Pour le panneau « Accès à PostgreSQL », je n'ai pas remplacé l'absence de données par zéro. Si l'exporter est arrêté, `pg_up` n'existe plus, et afficher 0 ferait croire que PostgreSQL est en panne alors qu'on ne sait simplement rien.

## Étape 13 bis : dashboard importé (bonus)

J'ai importé le dashboard communautaire 9628 (PostgreSQL Database) depuis grafana.com. Je l'ai nommé `Nova Services — PostgreSQL détaillé` et je l'ai relié à la source `Prometheus Nova`.

![Import du dashboard 9628](captures/tp6_27_import_9628.jpg)

J'ai choisi les filtres Release `nova-services`, Instance `postgres-exporter:9187` et Database `nova_services`. J'ai ensuite testé chaque requête du modèle directement dans Prometheus pour repérer les panneaux sans données.

| Problème trouvé | Cause | Adaptation |
|---|---|---|
| Panneaux Graph et Singlestat | anciens types de visualisation | Grafana 13 les a convertis en Time series et Stat, et j'ai enregistré le dashboard pour garder la conversion |
| « Start Time » vide | la métrique `pg_postmaster_start_time_seconds` n'est pas exposée par l'exporter dans sa configuration par défaut | panneau retiré |
| « Checkpoint Stats » vide | depuis PostgreSQL 17, les statistiques de checkpoint sont dans `pg_stat_checkpointer`, plus dans `pg_stat_bgwriter`, et l'exporter n'expose plus `pg_stat_bgwriter_checkpoint_*` | panneau retiré |
| « Buffers (bgwriter) » incomplet | `buffers_backend` et `buffers_checkpoint` n'existent plus dans `pg_stat_bgwriter` en PostgreSQL 17 | requêtes retirées, il reste `buffers_alloc` et `buffers_clean` |
| « Average CPU Usage », « Average Memory Usage », « Open File Descriptors » trompeurs | les métriques `process_*` viennent du processus postgres-exporter, pas de PostgreSQL | panneaux renommés pour indiquer qu'ils concernent l'exporter |
| « Average Memory Usage » faux | `rate()` appliqué à une jauge (`process_resident_memory_bytes`), ce qui donne une variation et pas une quantité de mémoire | `rate()` retiré : le panneau affiche maintenant environ 23 Mo de mémoire résidente |
| Filtre Database sur toutes les bases | la variable listait tous les `datname` | variable limitée aux bases du job `postgres` et réglée sur `nova_services` |

Le panneau « Active sessions » était vide au moment du test, mais ce n'était pas une incompatibilité. Sa requête se termine par `!= 0` et ne montre que les moments où une session est active. Il s'est rempli pendant la charge.

![Dashboard importé : compteurs, exporter et paramètres](captures/tp6_28_dashboard_importe_haut.jpg)

Panneaux validés, en comparant avec mon dashboard manuel et avec `pg_stat_database` :

| Panneau | Vérification |
|---|---|
| Version | affiche 17.12.0, comme `SELECT version()` |
| Max Connections | 100, la valeur de `max_connections` |
| Settings (Shared Buffers, Work Mem, etc.) | 128 MiB, 4 MiB, etc., identiques à `SHOW` |
| Transactions | les deux pics à environ 75 transactions/s correspondent aux 75 tps mesurés par pgbench |
| Active sessions | 2 sessions actives pendant la charge, les deux clients pgbench |
| Cache Hit Rate | 96 %, comme le calcul `blks_hit / (blks_hit + blks_read)` fait dans `pg_stat_database` (96,36 %) |
| Conflicts/Deadlocks | 0 interblocage, comme le panneau de mon dashboard manuel |

![Dashboard importé : statistiques de la base](captures/tp6_29_dashboard_importe_database_stats.jpg)

Le panneau Transactions du modèle utilise `irate()`, qui ne regarde que les deux dernières collectes. Il montre donc le vrai débit de pgbench, environ 75 par seconde. Mon panneau manuel utilise `rate(...[2m])`, qui fait la moyenne sur 2 minutes : comme le test dure 1 minute, le pic y est lissé à environ 45 par seconde.

![Dashboard importé : cache et fichiers temporaires](captures/tp6_30_dashboard_importe_cache_temp.jpg)

Comme indicateur supplémentaire, j'ai choisi le panneau « Temp File (Bytes) ». Il calcule `irate(pg_stat_database_temp_bytes[5m])`, c'est-à-dire le volume écrit chaque seconde dans des fichiers temporaires. Pendant la charge, il monte à environ 192 MiB par seconde. La requête de charge ne lit aucune table, mais `generate_series(1, 200000)` produit 200 000 lignes qui sont stockées avant d'être additionnées. Ce stockage dépasse `work_mem`, réglé à 4 Mo, et PostgreSQL l'écrit donc sur disque. `pg_stat_database` le confirme : `temp_files` vaut 8 855, du même ordre que le nombre de requêtes des deux tests (4 496 dans le premier). Sur une vraie application, une valeur élevée ici indique des tris ou des agrégations trop gros pour la mémoire, et c'est un signe qu'il faut revoir la requête ou augmenter `work_mem` pour cette requête.

Le panneau « Cache Hit Rate », lui, montre qu'environ 96 % des blocs lus sont trouvés dans le cache de PostgreSQL. Les 4 % restants ont dû être demandés au système, qui les lit sur le disque ou dans son propre cache.

## Étape 14 : charge contrôlée

J'ai créé `monitoring/charge.sql` :

```sql
SELECT sum(sqrt(i::double precision))
FROM generate_series(1, 200000) AS g(i);
```

Cette requête ne fait que des calculs, elle ne lit ni ne modifie les tables métier. `pgbench` est bien disponible dans le conteneur, en version 17.12, et le script a été copié dans `/tmp`.

![Version de pgbench et copie du script](captures/tp6_14_pgbench_version.png)

Dans un deuxième terminal, j'ai lancé `docker stats` sur le conteneur PostgreSQL. En fish, la substitution de commande s'écrit `(...)` et non `"$(...)"` :

```fish
docker stats (docker compose -f compose.yaml ps -q postgres)
```

Puis, dans le premier terminal :

```bash
dc exec -T -e PGOPTIONS="-c statement_timeout=5000" postgres pgbench -U nova_admin -d nova_services -n -c 2 -j 2 -T 60 -P 10 -f /tmp/tp6-charge.sql
```

Le test a tourné 60 secondes avec 2 clients : 4 496 requêtes traitées, aucune en échec, environ 75 par seconde pour une latence moyenne de 26,7 ms. Aucune requête n'a approché la limite de 5 secondes fixée par `statement_timeout`.

![Résultat de pgbench](captures/tp6_16_pgbench_resultat.png)

Pendant la charge, `docker stats` affiche environ 200 % de CPU pour le conteneur PostgreSQL :

![docker stats pendant la charge](captures/tp6_15_docker_stats_pendant.png)

Cette capture vient du second test, que j'ai lancé une dizaine de minutes après le premier (voir Difficultés rencontrées). Le CPU et la mémoire sont au même niveau dans les deux tests.

J'ai relevé les valeurs toutes les 3 à 5 secondes pendant tout le test. Le détail est dans `preuves/01_releves_charge.txt`.

| Indicateur | Avant | Pendant | Après |
|---|---|---|---|
| CPU du conteneur PostgreSQL | 0 % | 199 à 208 % | 0 % |
| Mémoire du conteneur | 79 MiB | 90 à 95 MiB | 80 MiB |
| Connexions à `nova_services` | 7 | 9 | 7 |
| Transactions validées/seconde (Grafana) | 2,3 | jusqu'à 45 | retour à 2,3 en 2 minutes environ |

![Grafana pendant la charge](captures/tp6_17_grafana_pendant_charge.jpg)

Le CPU dépasse 100 % parce que 100 % correspond à un cœur. Avec deux clients qui calculent en même temps, PostgreSQL utilise deux processus serveur, donc deux cœurs. Le client pgbench tourne aussi dans le conteneur, mais il ne fait presque rien d'autre qu'attendre les réponses.

Les connexions passent de 7 à 9 : ce sont les deux clients pgbench. La mémoire monte un peu, de 15 Mo environ, pour les deux processus serveur supplémentaires et leur mémoire de travail, puis redescend. Comme prévu, elle ne monte pas beaucoup, car la charge ne lit pas de tables.

Après le test, toutes les valeurs reviennent à leur niveau de départ. Le graphique des transactions redescend plus lentement que le CPU, car `rate(...[2m])` garde les observations du test dans sa fenêtre pendant encore 2 minutes.

![Grafana après les deux tests de charge](captures/tp6_18_grafana_apres_charge.jpg)

Sur cette dernière capture, on voit les deux tests et le retour au niveau initial après le premier. Le trou dans les courbes jusqu'à 16:17, heure locale, correspond à la mise en veille de mon poste (voir Difficultés rencontrées). La courbe des connexions reste à 9 jusqu'à 15:59 parce que Prometheus prolonge la dernière valeur connue pendant 5 minutes, et pas parce que le test a duré plus longtemps.

## Étape 15 : déclencher et résoudre une alerte

À 15:18:33 UTC, j'ai arrêté l'exporter avec `dc stop postgres-exporter`. Le détail des horaires est dans `preuves/02_alerte_exporter.txt`.

Après la collecte suivante, `up{job="postgres"}` vaut 0. `pg_up` ne vaut pas 0 : la requête ne renvoie plus rien, car c'est l'exporter qui fournissait cette métrique.

![up à 0 et pg_up absent](captures/tp6_19_up_zero_pg_up_absent.jpg)

L'alerte `ExporterPostgreSQLIndisponible` passe d'abord en Pending à 15:18:49. La condition est vraie, mais elle doit le rester 45 secondes.

![Alerte en Pending](captures/tp6_20_alerte_pending.jpg)

Elle passe ensuite en Firing, relevée à 15:19:52, soit un peu plus d'une minute après l'arrêt. Ce délai s'explique par l'intervalle de collecte (15 s), la durée `for: 45s` et l'intervalle d'évaluation (15 s).

![Alerte en Firing](captures/tp6_21_alerte_firing.jpg)

L'alerte `PostgreSQLIndisponible` reste inactive. Ce n'est pas un oubli : sa condition `pg_up == 0` ne peut pas être vraie quand `pg_up` n'existe plus. C'est l'alerte sur `up` qui couvre cette panne.

Dans Grafana, le panneau « État de la collecte » passe en rouge, « Collecte en échec ». Le panneau « Accès à PostgreSQL » affiche « No data » et non « Inaccessible », puisqu'on ne sait plus rien de l'état de PostgreSQL.

![Grafana pendant la panne de collecte](captures/tp6_22_grafana_collecte_en_echec.jpg)

À 15:20:07, j'ai relancé l'exporter avec `dc start postgres-exporter`. `up` repasse à 1 à 15:20:23, et `pg_up` revient à 1.

![up et pg_up revenus à 1](captures/tp6_23_retour_up_pg_up.jpg)

À 15:20:48, l'alerte n'est plus active, et les deux règles sont de nouveau inactives.

![Alertes revenues à l'état inactif](captures/tp6_24_alertes_retour_inactives.jpg)

Le dashboard Grafana est de nouveau vert :

![Grafana revenu à la normale](captures/tp6_25_grafana_retour_normal.jpg)

Le graphique de `up` sur 10 minutes résume l'incident : 1, puis 0 pendant environ 1 min 45 s, puis 1.

![Graphique de up pendant l'interruption](captures/tp6_26_graphe_up_interruption.jpg)

Dans ce TP, les alertes se consultent seulement dans Prometheus. Pour recevoir une notification par mail ou par messagerie, il faudrait ajouter Alertmanager.

## Étape 16 : lien avec le TP5

| Observation | Investigation à mener |
|---|---|
| CPU PostgreSQL élevé | examiner les requêtes actives dans `pg_stat_activity` et leurs plans avec `EXPLAIN` |
| Connexions nombreuses, CPU faible | rechercher des connexions inactives ou des sessions en attente |
| Requête lente avec un CPU faible | rechercher un verrou (`wait_event_type = 'Lock'`) ou une attente d'entrée-sortie |
| Transactions annulées en hausse | examiner les erreurs dans les journaux et les `ROLLBACK` de l'application |
| Exporter accessible, `pg_up = 0` | vérifier PostgreSQL, les identifiants de `nova_exporter` et le réseau |
| `pg_up = 1`, application en erreur | vérifier les droits et les requêtes de l'application, car l'exporter utilise son propre compte |

Pour le mini-défi, j'ai reproduit le blocage du TP5 sur le clavier (id 1, stock de 40) avec deux sessions `psql`. La sortie complète est dans `preuves/03_attente_verrou.txt`.

- Session A, à 15:24:09 : `BEGIN`, puis `UPDATE ventes.produits SET stock = stock + 1 WHERE id = 1;`. La transaction reste ouverte.
- Session B, à 15:24:12 : `BEGIN`, puis le même `UPDATE`, qui se met en attente.

Pendant l'attente, `pg_stat_activity` montre :

| Session | État | Attente | Bloquée par |
|---|---|---|---|
| A (PID 30506) | `idle in transaction` | `Client` / `ClientRead` | personne |
| B (PID 30513) | `active` | `Lock` / `transactionid` | 30506 |

Ce que j'ai observé pendant l'attente :
- CPU du conteneur : entre 0 et 8 %, donc proche du repos ;
- connexions dans Grafana : de 7 à 9, les deux sessions A et B ;
- interblocages : toujours 0.

![Grafana pendant l'attente de verrou](captures/tp6_31_verrou_grafana.jpg)

Le compteur d'interblocages reste à 0 parce qu'il n'y a pas d'interblocage : B attend A, mais A n'attend personne. Un interblocage, c'est quand A attend B et B attend A en même temps. PostgreSQL le détecte alors et annule une des deux transactions.

Une requête bloquée consomme très peu de CPU parce qu'elle ne calcule rien : le processus de B est endormi en attendant que le verrou soit libéré. C'est pour cela qu'un CPU faible n'est pas forcément bon signe, et qu'il faut regarder les attentes et pas seulement le CPU.

À 15:26:39, A a fait `ROLLBACK`. L'`UPDATE` de B s'est alors terminé, après environ 2 min 27 s d'attente, puis B a fait `ROLLBACK` à son tour. Le stock final est de 40.

## Étape 17 : dépannage

Je n'ai pas eu besoin du tableau de dépannage du sujet, sauf pour le raccourci `dc` en fish (voir l'étape 10). Toutes les variables étaient présentes dans `.env`, et le mot de passe de l'exporter correspondait du premier coup : sinon, `pg_up` aurait valu 0 et les journaux de l'exporter auraient affiché `password authentication failed`.

## Étape 18 : enregistrer et arrêter

J'ai exporté les deux dashboards en JSON dans le dossier `dashboards/` :
- `nova-services-supervision-postgresql.json` : le dashboard manuel ;
- `nova-services-postgresql-detaille.json` : le dashboard importé et adapté.

Le dashboard importé a été enregistré par Grafana 13 au format de schéma v2 (`elements` et `layout`), qui est le format de cette version. Le dashboard manuel est au format classique (`panels`). J'ai testé les deux fichiers avec Dashboards → New → Import dans un Grafana 13.3.2 vierge, relié au même Prometheus : ils s'importent et affichent des données. Les panneaux désignent la source `Prometheus Nova` par son identifiant interne, donc dans un autre Grafana il faut créer la source avec le même identifiant ou la resélectionner.

J'ai ensuite supprimé le script de charge du conteneur et arrêté les trois services de supervision, sans supprimer les volumes (`preuves/04_arret_supervision.txt`) :

```bash
dc exec postgres rm -f /tmp/tp6-charge.sql
dc stop grafana prometheus postgres-exporter
```

Les volumes `prometheus_data` et `grafana_data` sont conservés, ainsi que ceux des TP précédents. Je n'ai pas utilisé `docker compose down -v`, qui aurait pu supprimer les volumes et toutes les données de `nova_services`. Pour reprendre :

```bash
dc start prometheus grafana postgres-exporter
```

## Questions de compréhension

1. Rôle de postgres-exporter : il se connecte à PostgreSQL avec un compte de supervision, lit les vues de statistiques (`pg_stat_database`, `pg_stat_activity`, `pg_settings`…) et les traduit en métriques au format Prometheus, sur `http://postgres-exporter:9187/metrics`.
2. Différence entre Prometheus et Grafana : Prometheus collecte les métriques, les stocke avec leur historique et évalue les alertes. Grafana ne stocke rien : il interroge Prometheus en PromQL et affiche les résultats dans des dashboards.
3. Pourquoi un compte PostgreSQL dédié : `nova_exporter` n'a que les droits de supervision (`pg_monitor` et `CONNECT`). Il ne peut ni modifier des données ni administrer le serveur. Si son mot de passe fuit, le risque est limité, et on peut le désactiver sans toucher aux autres comptes.
4. Différence entre `up` et `pg_up` : `up` est calculé par Prometheus et indique s'il a réussi à collecter l'exporter. `pg_up` est fourni par l'exporter et indique s'il a réussi à se connecter à PostgreSQL. Dans mon test, l'exporter était arrêté : `up` valait 0 et `pg_up` n'existait plus.
5. Pourquoi `/etc/prometheus/prometheus.yml` avec promtool : `promtool` tourne dans un conteneur Prometheus, où le dossier `monitoring/` de mon poste est monté sur `/etc/prometheus`. Il ne connaît que les chemins du conteneur.
6. Ce que calcule `rate(...[2m])` : la vitesse moyenne d'augmentation d'un compteur par seconde, sur les observations des 2 dernières minutes. Il gère aussi la remise à zéro d'un compteur après un redémarrage.
7. Une connexion ouverte est-elle nécessairement active ? Non. Sur les 7 connexions au repos, les 5 de pgAdmin étaient `idle`. `pg_stat_database_numbackends` compte toutes les connexions, actives ou non.
8. Une transaction annulée indique-t-elle toujours une panne ? Non. Un `ROLLBACK` volontaire, comme ceux de mon mini-défi, augmente aussi le compteur. Il faut regarder si la hausse est inhabituelle et lire les erreurs dans les journaux.
9. Pourquoi une requête bloquée consomme peu de CPU : elle ne calcule rien, son processus attend que le verrou soit libéré. Pendant le mini-défi, le CPU est resté proche du repos alors que B attendait depuis plus de 2 minutes.
10. Pourquoi le CPU d'un conteneur peut dépasser 100 % : 100 % correspond à un cœur entier. Pendant la charge, les deux clients faisaient travailler deux processus PostgreSQL en parallèle, d'où environ 200 %.
11. Différence entre une métrique absente et une valeur à zéro : une valeur à 0 est une information, par exemple `up = 0` veut dire que la collecte a échoué. Une métrique absente veut dire qu'on ne sait rien, par exemple `pg_up` quand l'exporter est arrêté. Remplacer l'absence par 0 ferait croire à tort que PostgreSQL est en panne.
12. Pourquoi un dashboard importé peut demander des adaptations : il a été conçu pour une autre version de l'exporter, de PostgreSQL ou de Grafana, et avec d'autres labels. Dans le 9628, des métriques n'existaient plus en PostgreSQL 17, des panneaux mesuraient l'exporter au lieu de PostgreSQL, et une requête appliquait `rate()` à une jauge.

## Difficultés rencontrées

Mon terminal est en fish. La fonction `dc` du sujet est écrite en Bash, et fish a répondu `Unknown command: dc`. Je l'ai réécrite avec la syntaxe de fish. Pour `docker stats`, j'ai aussi remplacé `"$(...)"` par `(...)`.

J'ai voulu relancer la charge pour faire la capture de `docker stats`, mais le CPU n'est pas monté. Les relevés montraient qu'aucune connexion pgbench n'avait été ouverte : la commande n'était pas partie correctement. Je l'ai relancée d'un seul bloc dans le bon terminal, et j'ai retrouvé environ 200 % de CPU comme lors du premier test.

Mon poste s'est mis en veille juste après ce test, entre 14:54 et 15:17 UTC. Pendant ce temps, ni Prometheus ni mes relevés n'ont fonctionné, ce qui laisse un trou dans les courbes de Grafana. La fin du second test n'a donc pas été enregistrée, mais le premier test montre bien le retour au niveau initial.

Mon premier export du dashboard importé ne pouvait pas être réimporté : Grafana répondait `dashboard appears to be in v2 format`. Le fichier ne contenait que le contenu du dashboard, sans l'en-tête `apiVersion`, `kind` et `metadata` attendu par le format v2. Je l'ai ajouté, puis j'ai refait le test d'import.

Pour le mini-défi, j'avais affiché `now()` après l'`UPDATE` de B pour mesurer la fin de l'attente. Le résultat donnait 15:24:12, l'heure du début. En fait, `now()` renvoie l'heure de début de la transaction, et pas l'heure réelle. J'ai donc utilisé l'heure du `ROLLBACK` de A, 15:26:39, qui est le moment où B a été débloquée. Il aurait fallu utiliser `clock_timestamp()`.

## État en fin de TP

Le compte `nova_exporter` est conservé, avec `pg_monitor` et `CONNECT`. Le stock du clavier est de 40, et aucune session de test n'est restée ouverte. Le script de charge a été supprimé du conteneur. Prometheus, Grafana et postgres-exporter sont arrêtés, mais leurs volumes sont conservés avec les métriques, la source `Prometheus Nova` et les deux dashboards. PostgreSQL et pgAdmin tournent toujours.
