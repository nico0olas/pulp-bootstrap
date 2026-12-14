# Upgrade de Pulp

Cette procedure sert a upgrader l'application Pulp geree par Docker Compose.
Elle garde les versions explicites dans `.env` et evite les tags flottants comme
`stable` ou `latest`.

## Versions Actuelles de Reference

Les versions figees dans `.env.example` sont:

```env
PULP_IMAGE=quay.io/pulp/pulp-minimal:3.126.0
PULP_WEB_IMAGE=quay.io/pulp/pulp-web:3.126.0
POSTGRES_IMAGE=docker.io/library/postgres:16.16
REDIS_IMAGE=docker.io/library/redis:8.10.5
```

Pour upgrader Pulp, modifier uniquement `PULP_IMAGE` et `PULP_WEB_IMAGE`, en
gardant le meme tag pour les deux images.

Les upgrades PostgreSQL et Redis doivent etre traites separement. Ne melange pas
un upgrade Pulp avec un upgrade majeur PostgreSQL.

Avant de revenir a une version anterieure de Redis, verifier qu'elle peut lire
le format RDB du volume persistant. Redis 7.4 ne peut pas lire une base AOF
au format RDB 15.

## Backup Minimal Avant Upgrade

On ne sauvegarde pas les repositories complets ici. Ils peuvent peser plusieurs
centaines de Go ou plusieurs To, et le contenu des paquets ne change normalement
pas lors d'un upgrade applicatif Pulp.

Le minimum a sauvegarder avant migration:

- PostgreSQL, car il contient l'etat Pulp, les repositories, publications,
  distributions, taches et references aux contenus;
- `.env`, car il contient les versions et secrets locaux;
- `config/`, `compose.yaml`, `scripts/` et `docs/`;
- `PULP_CERTS_DIR`, surtout `database_fields.symmetric.key`.

Commande:

```bash
set -a
source .env
set +a

BACKUP_DIR="upgrade-backups/$(date +%F-%H%M%S)"
mkdir -p "$BACKUP_DIR"

docker compose exec -T postgres \
  pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB" \
  > "$BACKUP_DIR/postgres.sql"

cp .env "$BACKUP_DIR/env.secret"
tar -czf "$BACKUP_DIR/config.tar.gz" compose.yaml config scripts docs README.md .env.example
tar -czf "$BACKUP_DIR/certs.tar.gz" -C "$(dirname "$PULP_CERTS_DIR")" "$(basename "$PULP_CERTS_DIR")"
chmod 600 "$BACKUP_DIR/env.secret" "$BACKUP_DIR/postgres.sql"
```

Le storage Pulp (`PULP_STORAGE_DIR`) n'est pas copie par cette procedure. Si tu
veux une securite supplementaire, fais plutot un snapshot disque/storage avant
l'upgrade, sans l'integrer au workflow applicatif.

## Procedure d'Upgrade Pulp

1. Verifier l'etat courant:

```bash
docker compose ps
.venv/bin/pulp --config .pulp/cli.toml status
```

2. Verifier qu'aucune grosse tache n'est en cours:

```bash
.venv/bin/pulp --config .pulp/cli.toml --format json task list \
  | jq '.[] | select(.state == "running" or .state == "waiting") | {pulp_href, name, state}'
```

3. Modifier `.env` avec les nouveaux tags Pulp:

```env
PULP_IMAGE=quay.io/pulp/pulp-minimal:<nouvelle-version>
PULP_WEB_IMAGE=quay.io/pulp/pulp-web:<nouvelle-version>
```

4. Tirer les nouvelles images:

```bash
docker compose --env-file .env -f compose.yaml pull
```

5. Stopper les services applicatifs:

```bash
docker compose --env-file .env -f compose.yaml stop \
  pulp_worker pulp_api pulp_content pulp_web
```

6. Forcer les jobs one-shot a se relancer avec la nouvelle image:

```bash
docker compose --env-file .env -f compose.yaml rm -sf \
  migration_service set_init_password_service
```

7. Relancer PostgreSQL/Redis puis executer la migration:

```bash
docker compose --env-file .env -f compose.yaml up -d postgres redis
docker compose --env-file .env -f compose.yaml up migration_service
```

Si la migration echoue, ne redemarre pas Pulp. Consulte:

```bash
docker compose logs migration_service
```

8. Redemarrer Pulp:

```bash
docker compose --env-file .env -f compose.yaml up -d \
  --scale "pulp_api=${PULP_API_REPLICAS:-1}" \
  --scale "pulp_content=${PULP_CONTENT_REPLICAS:-1}" \
  --scale "pulp_worker=${PULP_WORKER_REPLICAS:-2}"
```

9. Valider:

```bash
docker compose ps
curl -k "$PULP_CONTENT_ORIGIN/pulp/api/v3/status/"
.venv/bin/pulp --config .pulp/cli.toml status
scripts/repos-list.sh
scripts/distributions-list.sh
```

Tester ensuite un client `apt update` ou `dnf makecache` sur un canal `dev` ou
`prod`.

## Rollback

Si la migration n'a pas ete executee, remettre les anciens tags dans `.env`,
puis relancer:

```bash
docker compose pull
scripts/bootstrap.sh
```

Si la migration PostgreSQL a deja ete executee, ne fais pas un simple downgrade
d'image. Le rollback propre consiste a restaurer:

- le dump PostgreSQL;
- `.env`;
- `config/`, `compose.yaml`, `scripts/`;
- `PULP_CERTS_DIR`.

Le storage Pulp peut rester en place dans la majorite des cas, car les paquets
stockes ne sont pas censes etre modifies par une migration applicative. Si un
incident touche le storage lui-meme, restaurer le snapshot disque/storage.

## Regle Simple

- Upgrade Pulp: modifier `PULP_IMAGE` et `PULP_WEB_IMAGE`, `docker compose pull`,
  relancer `migration_service`, puis redemarrer.
- Upgrade PostgreSQL: procedure separee.
- Upgrade Redis: procedure separee.
- Ne jamais utiliser `docker compose down -v` pour upgrader.

