# Pulp OS Repository Infrastructure

Infrastructure Docker Compose pour heberger Pulp avec distributions nommees de
repositories Debian, Ubuntu et Rocky.

## Objectif du repo

Ce repo sert a mettre en place une infra Pulp orientee gestion de repositories
systeme. L'idee est de synchroniser completement des depots Debian/APT et
RPM/DNF depuis leurs upstreams, puis de controler ce qui est expose aux
machines clientes.

Le fonctionnement attendu est le suivant:

1. Pulp synchronise un repository upstream, par exemple Debian 12 bookworm ou
   Rocky 9 BaseOS. Avec une sync complete, les paquets et metadonnees sont
   copies localement dans le stockage Pulp.
2. On cree une publication depuis une version du repository synchronise. Cette
   publication represente un etat fige du repository a ce moment-la. C'est ce
   qui permet de garder un niveau de mise a jour stable, meme si l'upstream
   continue d'evoluer.
3. On cree une distribution qui expose cette publication a une URL HTTP(S).
   C'est cette URL que les clients `apt`, `dnf` ou `yum` utilisent.
4. On peut ensuite creer plusieurs distributions qui pointent vers la meme
   publication ou vers des publications differentes: `dev`, `pre-prod`, `prod`,
   `client-a`, `validation-2026-06`, etc. Les noms sont libres.

Dans ce modele, ce qu'on appelle souvent un "snapshot" est simplement une
distribution nommee qui pointe vers une publication donnee. Le nom peut etre une
date, un numero de validation, un nom d'environnement ou n'importe quelle valeur
utile pour l'exploitation. La promotion consiste a faire pointer une
distribution cible vers la publication deja validee d'une autre distribution,
sans resynchroniser et sans relancer les conteneurs.

Le but final est de pouvoir gerer plusieurs niveaux de mise a jour OS:

- tester les nouvelles synchronisations sur une distribution de validation;
- figer un etat connu et le conserver;
- promouvoir cet etat vers une URL stable utilisee par les serveurs;
- revenir rapidement a une publication precedente en cas de probleme.

## Demarrage rapide

Prerequis CLI sur la machine qui execute les scripts:

```bash
# macOS
brew install yq

# Ubuntu/Debian: installer mikefarah/yq v4 depuis le paquet GitHub officiel
# ou via ton gestionnaire de paquets interne.
```

1. Resoudre `pulp.internal` vers la VM.
2. Placer le certificat TLS interne dans `/srv/pulp/certs/tls.crt` et la cle
   dans `/srv/pulp/certs/tls.key`.

Si `scripts/bootstrap.sh` affiche `ERROR: Missing TLS files`, tu peux generer
un certificat auto-signe pour un test local:

```bash
mkdir -p ./srv/pulp/certs

openssl req -x509 -nodes -newkey rsa:4096 -days 30 \
  -keyout ./srv/pulp/certs/tls.key \
  -out ./srv/pulp/certs/tls.crt \
  -subj "/CN=pulp.internal" \
  -addext "subjectAltName=DNS:pulp.internal"
```

Pour une vraie infra, remplace ce certificat par un certificat signe par ta CA
interne et fais confiance a cette CA sur les clients apt/dnf.

Pulp a aussi besoin d'une cle symetrique pour chiffrer certains champs sensibles
en base PostgreSQL. Si `scripts/bootstrap.sh` affiche
`ERROR: Missing Pulp database encryption key`, genere-la une seule fois:

```bash
openssl rand -base64 32 > ./srv/pulp/certs/database_fields.symmetric.key
chmod 600 ./srv/pulp/certs/database_fields.symmetric.key
```

Cette cle doit etre sauvegardee avec tes secrets d'infra. Ne la regenere pas
apres avoir commence a utiliser Pulp.

3. Preparer l'environnement:

```bash
cp .env.example .env
chmod 600 .env
```

4. Remplir les valeurs `change-me-*` dans `.env`, puis lancer le setup initial:

```bash
scripts/bootstrap.sh
scripts/cli-install.sh
scripts/repos-create.sh
scripts/repos-sync.sh
```

Ces commandes font uniquement le bootstrap de l'application:

- `bootstrap.sh`: prepare les dossiers, valide `compose.yaml`, demarre Pulp.
- `cli-install.sh`: installe le CLI Pulp local et configure `.pulp/cli.toml`.
- `repos-create.sh`: cree les remotes/repositories declares dans `config/repositories.yaml`.
- `repos-sync.sh`: synchronise ces repositories depuis les upstreams.

Ensuite, l'administration quotidienne consiste a creer une publication, creer
une distribution, puis eventuellement promouvoir cette distribution:

```bash
PUB_HREF="$(
  scripts/publication-create.sh --repo rpm-rocky-9-baseos-x86_64 \
    | awk -F ': ' '/^Publication:/ { print $2 }'
)"
scripts/distribution-create.sh baseos-valid \
  --repo rpm-rocky-9-baseos-x86_64 \
  --publication "$PUB_HREF"
scripts/promote.sh rpm-rocky-9-baseos-x86_64 baseos-valid dev
```

`scripts/cli-install.sh` cree un environnement virtuel Python local dans `.venv`
par defaut et installe le CLI Pulp dedans. Il ecrit aussi la configuration du
CLI dans `.pulp/cli.toml`, ignore par Git, au lieu de modifier ta configuration
utilisateur globale. Les autres scripts utilisent automatiquement ce venv et
cette config locale.

Pour un test local avec certificat auto-signe, garde dans `.env`:

```env
PULP_CLI_VERIFY_SSL=false
```

En production, installe ta CA interne dans le trust store du CLI, puis mets:

```env
PULP_CLI_VERIFY_SSL=true
```

Les operations detaillees sont dans [docs/OPERATIONS.md](docs/OPERATIONS.md).

## Configuration des Repositories

L'inventaire metier des repositories a synchroniser est dans
[config/repositories.yaml](config/repositories.yaml). Les scripts
`repos-create.sh`, `repos-sync.sh` et `distribution-create.sh` lisent ce fichier avec
`yq` v4.

Pour ajouter ou retirer un depot, modifie ce YAML plutot que les scripts. Exemple
minimal:

```yaml
repositories:
  deb:
    - name: deb-debian-12-bookworm-amd64
      base_path: apt/debian/12/bookworm
      remote:
        url: http://deb.debian.org/debian/
        distribution: bookworm
        architecture: amd64
        components:
          - main
  rpm:
    - name: rpm-rocky-9-baseos-x86_64
      base_path: rpm/rocky/9/BaseOS
      remote:
        url: https://download.rockylinux.org/pub/rocky/9/BaseOS/x86_64/os/
        sync_policy: mirror_content_only
```

## Scripts d'aide

Les scripts dans `scripts/` sont des aides pour les commandes courantes de cette
infra: creer les remotes/repositories declares, synchroniser, creer une
publication, creer une distribution, promouvoir une distribution et lister les
objets utiles.

Ils ne remplacent pas le CLI Pulp. Pour un usage avance ou une personnalisation
fine, utilise directement `.venv/bin/pulp --config .pulp/cli.toml ...` avec les
options officielles de Pulp.

### Setup Initial

| Script | Role | Equivalent CLI principal |
| --- | --- | --- |
| `bootstrap.sh` | Prepare l'environnement Docker Compose et demarre Pulp. | `docker compose config`, puis `docker compose up -d` |
| `cli-install.sh` | Installe/configure le CLI Pulp local. | `pulp config create --location .pulp/cli.toml ...` |
| `repos-create.sh` | Cree ou met a jour les remotes/repositories du YAML. | `pulp deb/rpm remote create/update`, `pulp deb/rpm repository create/update` |
| `repos-sync.sh` | Synchronise les repositories declares. | `pulp deb repository sync`, `pulp rpm repository sync --sync-policy ...` |

### Administration Courante

| Script | Role | Equivalent CLI principal |
| --- | --- | --- |
| `repos-list.sh` | Liste les repositories declares dans le YAML. | Lecture de `config/repositories.yaml` |
| `publication-create.sh` | Cree une publication depuis un repository/version. | `pulp deb/rpm publication create --repository ... [--version ...]` |
| `distribution-create.sh` | Cree ou met a jour une distribution depuis une publication. | `pulp deb/rpm distribution create/update --publication ...` |
| `promote.sh` | Pointe une distribution cible libre vers la publication d'une distribution source. | `pulp deb/rpm distribution show`, puis `distribution create/update --publication ...` |
| `publications-list.sh` | Liste les publications Pulp. | `pulp deb/rpm publication list` |
| `distributions-list.sh` | Liste les distributions Pulp exposees aux clients. | `pulp deb/rpm distribution list` |

Creer une publication puis une distribution avec les scripts:

```bash
# Lister les repositories disponibles
scripts/repos-list.sh

# Creer une publication depuis la derniere version synchronisee.
# Ajoute --version <numero> pour publier une version precise.
PUB_HREF="$(
  scripts/publication-create.sh --repo rpm-rocky-9-baseos-x86_64 \
    | awk -F ': ' '/^Publication:/ { print $2 }'
)"

# Creer une distribution depuis cette publication
scripts/distribution-create.sh baseos-valid \
  --repo rpm-rocky-9-baseos-x86_64 \
  --publication "$PUB_HREF"
```

Le nom court de distribution est libre. Le script cree le nom Pulp complet en
prefixant avec le repository, et utilise le nom court dans l'URL.
Par exemple `baseos-valid` devient:

```text
Name:       rpm-rocky-9-baseos-x86_64-baseos-valid
Short name: baseos-valid
URL:        https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/baseos-valid/
```

Une distribution expose toujours une publication existante.

Lister les publications creees dans Pulp:

```bash
scripts/publications-list.sh
```

Ce listing interroge Pulp directement, sans filtre sur les environnements.

Pour voir les URLs exposees, liste les distributions:

```bash
scripts/distributions-list.sh
```

Le champ `Name` est le nom complet dans Pulp. Le champ `Short name` est le nom
pratique a recopier dans les scripts.

Promouvoir un repository depuis une distribution existante vers une autre
distribution libre:

```bash
scripts/promote.sh rpm-rocky-9-baseos-x86_64 baseos-valid dev
scripts/promote.sh rpm-rocky-9-baseos-x86_64 baseos-valid pre-prod
scripts/promote.sh rpm-rocky-9-baseos-x86_64 rpm-rocky-9-baseos-x86_64-baseos-valid client-a
```

`promote.sh` lit la distribution source dans Pulp, recupere la publication
associee, puis cree ou met a jour la distribution cible. Le deuxieme argument
peut etre le `Short name` ou le `Name` complet. Le troisieme argument est libre:
`dev`, `pre-prod`, `prod`, `client-a`, `validation-2026-06`, etc.

## Publications et Distributions Manuelles

Les scripts `distribution-create.sh` et `promote.sh` automatisent cette partie, mais
il est utile de comprendre les commandes Pulp brutes.

Le flux manuel est toujours:

```text
1. sync du repository
2. publication d'une version precise du repository
3. distribution qui expose cette publication a une URL
4. configuration du client apt/dnf sur cette URL
```

Une **publication** est un etat publiable et fige d'un repository. Une
**distribution** est l'URL servie aux clients. Les clients ne consomment pas
directement le repository interne Pulp, ils consomment une distribution.

### Exemple RPM: Rocky 9 BaseOS

Synchroniser le repository:

```bash
.venv/bin/pulp --config .pulp/cli.toml rpm repository sync \
  --name rpm-rocky-9-baseos-x86_64 \
  --sync-policy mirror_content_only
```

Verifier la derniere version disponible dans Pulp:

```bash
.venv/bin/pulp --config .pulp/cli.toml --format json rpm repository show \
  --name rpm-rocky-9-baseos-x86_64 \
  | jq '{name, latest_version_href}'
```

Creer une publication depuis la derniere version du repository:

```bash
PUB_HREF="$(
  .venv/bin/pulp --config .pulp/cli.toml --format json rpm publication create \
    --repository rpm-rocky-9-baseos-x86_64 \
    | jq -r '.pulp_href // .created_resources[0]'
)"

echo "$PUB_HREF"
```

Si tu veux publier une version precise au lieu de la derniere, ajoute
`--version <numero>`. Exemple:

```bash
.venv/bin/pulp --config .pulp/cli.toml --format json rpm publication create \
  --repository rpm-rocky-9-baseos-x86_64 \
  --version 1
```

Creer une distribution nommee:

```bash
.venv/bin/pulp --config .pulp/cli.toml rpm distribution create \
  --name rpm-rocky-9-baseos-x86_64-baseos-valid \
  --base-path rpm/rocky/9/BaseOS/baseos-valid \
  --publication "$PUB_HREF"
```

Cette distribution expose:

```text
https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/baseos-valid/
```

Creer ensuite une distribution d'environnement, par exemple `dev`, qui pointe
vers la meme publication:

```bash
.venv/bin/pulp --config .pulp/cli.toml rpm distribution create \
  --name rpm-rocky-9-baseos-x86_64-dev \
  --base-path rpm/rocky/9/BaseOS/dev \
  --publication "$PUB_HREF"
```

Si la distribution `dev` existe deja, on la met a jour pour pointer vers la
nouvelle publication:

```bash
.venv/bin/pulp --config .pulp/cli.toml rpm distribution update \
  --name rpm-rocky-9-baseos-x86_64-dev \
  --publication "$PUB_HREF"
```

Exemple de client Rocky:

```ini
[pulp-rocky-9-baseos-dev]
name=Pulp Rocky 9 BaseOS Dev
baseurl=https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/dev/
enabled=1
gpgcheck=0
```

Puis:

```bash
dnf clean all
dnf makecache
```

En production, garde `gpgcheck=1` et configure les cles GPG appropriees.

### Exemple DEB: Debian 12 Bookworm

Synchroniser le repository:

```bash
.venv/bin/pulp --config .pulp/cli.toml deb repository sync \
  --name deb-debian-12-bookworm-amd64
```

Verifier la derniere version disponible:

```bash
.venv/bin/pulp --config .pulp/cli.toml --format json deb repository show \
  --name deb-debian-12-bookworm-amd64 \
  | jq '{name, latest_version_href}'
```

Creer une publication depuis la derniere version:

```bash
PUB_HREF="$(
  .venv/bin/pulp --config .pulp/cli.toml --format json deb publication create \
    --repository deb-debian-12-bookworm-amd64 \
    | jq -r '.pulp_href // .created_resources[0]'
)"

echo "$PUB_HREF"
```

Creer une distribution nommee:

```bash
.venv/bin/pulp --config .pulp/cli.toml deb distribution create \
  --name deb-debian-12-bookworm-amd64-bookworm-valid \
  --base-path apt/debian/12/bookworm/bookworm-valid \
  --publication "$PUB_HREF"
```

Creer une distribution `dev`:

```bash
.venv/bin/pulp --config .pulp/cli.toml deb distribution create \
  --name deb-debian-12-bookworm-amd64-dev \
  --base-path apt/debian/12/bookworm/dev \
  --publication "$PUB_HREF"
```

Ou mettre a jour `dev` si elle existe deja:

```bash
.venv/bin/pulp --config .pulp/cli.toml deb distribution update \
  --name deb-debian-12-bookworm-amd64-dev \
  --publication "$PUB_HREF"
```

Exemple de client Debian:

```bash
cat >/etc/apt/sources.list.d/pulp-bookworm-dev.list <<'EOF'
deb https://pulp.internal/pulp/content/apt/debian/12/bookworm/dev/ bookworm main contrib non-free non-free-firmware
EOF

apt update
```

### Regles d'usage

- Cree une publication juste apres une sync reussie si tu veux figer cet etat.
- Utilise une distribution nommee pour garder une URL stable.
- Tu peux utiliser des noms standards comme `dev`, `staging` et `prod` pour les
  distributions mobiles, mais Pulp n'impose pas ces noms et les scripts non plus.
- Pour rollback, mets simplement `prod` a jour vers l'ancienne publication.
- Evite `--repository` sur une distribution de production: cela auto-distribue
  le repository et peut exposer la derniere sync sans etape de validation.
- Si un sync echoue, comme CRB dans nos tests, ne publie pas ce repository tant
  qu'il n'a pas une version synchronisee valide.

## Tester avec un Conteneur Rocky

Cette section permet de verifier rapidement qu'une distribution RPM Pulp est
consommable par un client `dnf`.

L'exemple utilise:

```text
https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/dev/
```

Sur Mac Apple Silicon, force `linux/amd64`, car le repository synchronise est
`x86_64`.

### Test Interactif

Lancer un conteneur Rocky:

```bash
docker run --rm -it \
  --platform linux/amd64 \
  --name rocky-pulp-test \
  --add-host=pulp.internal:host-gateway \
  rockylinux:9 \
  bash
```

Dans le conteneur, desactiver les repositories Rocky officiels:

```bash
mkdir -p /etc/yum.repos.d/disabled
mv /etc/yum.repos.d/*.repo /etc/yum.repos.d/disabled/
```

Creer le repository Pulp:

```bash
cat >/etc/yum.repos.d/pulp-baseos-dev.repo <<'EOF'
[pulp-rocky-9-baseos-dev]
name=Pulp Rocky 9 BaseOS Dev
baseurl=https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/dev/
enabled=1
gpgcheck=0
sslverify=0
timeout=20
EOF
```

Tester `dnf`:

```bash
dnf clean all
dnf -v makecache --setopt=metadata_expire=0
dnf repolist -v
dnf list bash
```

Le test est bon si `dnf repolist -v` affiche le repo
`pulp-rocky-9-baseos-dev` et un nombre de paquets.

### Test One-Shot

Pour lancer le meme test sans entrer dans le conteneur:

```bash
docker run --rm \
  --platform linux/amd64 \
  --add-host=pulp.internal:host-gateway \
  rockylinux:9 \
  bash -lc '
    mkdir -p /etc/yum.repos.d/disabled
    mv /etc/yum.repos.d/*.repo /etc/yum.repos.d/disabled/
    cat >/etc/yum.repos.d/pulp-baseos-dev.repo <<EOF
[pulp-rocky-9-baseos-dev]
name=Pulp Rocky 9 BaseOS Dev
baseurl=https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/dev/
enabled=1
gpgcheck=0
sslverify=0
timeout=20
EOF
    dnf clean all
    dnf -v makecache --setopt=metadata_expire=0
    dnf repolist -v
  '
```

### Debug Reseau

Si `dnf` reste bloque a `0 B/s`, verifier depuis le conteneur:

```bash
getent hosts pulp.internal
curl -kI https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/dev/repodata/repomd.xml
```

Le `curl` doit repondre `HTTP/1.1 200 OK`.

Pour un test local avec certificat auto-signe, `sslverify=0` est acceptable.
En production, installe la CA interne sur les clients et remets `sslverify=1`.

## Tester avec un Conteneur Debian

Cette section permet de verifier rapidement qu'une distribution APT Pulp est
consommable par un client `apt`.

L'exemple utilise:

```text
https://pulp.internal/pulp/content/apt/debian/12/bookworm/dev/
```

Il faut avoir cree une publication puis une distribution `dev` pour
`deb-debian-12-bookworm-amd64`.

### Test Interactif

Lancer un conteneur Debian:

```bash
docker run --rm -it \
  --platform linux/amd64 \
  --name debian-pulp-test \
  --add-host=pulp.internal:host-gateway \
  debian:12 \
  bash
```

Dans le conteneur, remplacer les sources APT par le depot Pulp:

```bash
rm -f /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list

cat >/etc/apt/sources.list <<'EOF'
deb [trusted=yes] https://pulp.internal/pulp/content/apt/debian/12/bookworm/dev/ bookworm main contrib non-free non-free-firmware
EOF
```

Pour un test local avec certificat auto-signe, desactiver temporairement la
verification TLS APT:

```bash
cat >/etc/apt/apt.conf.d/99pulp-test <<'EOF'
Acquire::https::Verify-Peer "false";
Acquire::https::Verify-Host "false";
EOF
```

Tester `apt`:

```bash
apt clean
apt update
apt-cache policy bash
```

Le test est bon si `apt update` telecharge les indexes depuis
`pulp.internal` et si `apt-cache policy bash` affiche le depot Pulp.

### Test One-Shot

Pour lancer le meme test sans entrer dans le conteneur:

```bash
docker run --rm \
  --platform linux/amd64 \
  --add-host=pulp.internal:host-gateway \
  debian:12 \
  bash -lc '
    rm -f /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list
    cat >/etc/apt/sources.list <<EOF
deb [trusted=yes] https://pulp.internal/pulp/content/apt/debian/12/bookworm/dev/ bookworm main contrib non-free non-free-firmware
EOF
    cat >/etc/apt/apt.conf.d/99pulp-test <<EOF
Acquire::https::Verify-Peer "false";
Acquire::https::Verify-Host "false";
EOF
    apt clean
    apt update
    apt-cache policy bash
  '
```

### Debug Reseau

Si `apt update` n'arrive pas a joindre Pulp, verifier depuis le conteneur:

```bash
getent hosts pulp.internal
apt-get update
```

Si `curl` n'est pas installe dans le conteneur, tu peux le tester en one-shot
sans modifier le conteneur courant:

```bash
docker run --rm \
  --platform linux/amd64 \
  --add-host=pulp.internal:host-gateway \
  debian:12 \
  bash -lc '
    apt-get update >/dev/null
    apt-get install -y curl >/dev/null
    curl -kI https://pulp.internal/pulp/content/apt/debian/12/bookworm/dev/dists/bookworm/Release
  '
```

Le `curl` doit repondre `HTTP/1.1 200 OK`.

Pour un vrai client, evite `[trusted=yes]` et les options
`Verify-Peer/Verify-Host false`: installe la CA interne et configure la cle de
signature APT du repository.

## Exploitation

Demarrer ou appliquer la configuration courante:

```bash
scripts/bootstrap.sh
```

Arreter tous les services sans supprimer les donnees:

```bash
docker compose down
```

Redemarrer tous les services:

```bash
docker compose down
scripts/bootstrap.sh
```

Redemarrer un service precis:

```bash
docker compose restart pulp_api
docker compose restart pulp_content
docker compose restart pulp_worker
docker compose restart pulp_web
```

Suivre l'etat apres redemarrage:

```bash
docker compose ps --all
docker compose logs -f pulp_api pulp_content pulp_worker
```

Scaler les workers pendant une grosse synchronisation:

```bash
docker compose up -d --scale pulp_worker=4
```

Revenir au nombre de workers defini dans `.env`:

```bash
scripts/bootstrap.sh
```

Mettre a jour les images Docker:

```bash
docker compose pull
docker compose down
scripts/bootstrap.sh
```

Verifier apres mise a jour:

```bash
docker compose ps --all
curl -k https://pulp.internal/pulp/api/v3/status/
.venv/bin/pulp --config .pulp/cli.toml status
```

Nettoyer les anciennes images Docker non utilisees:

```bash
docker image prune
```

Ne lance pas `docker compose down -v` en exploitation normale: cette commande
supprime les volumes Docker et peut effacer PostgreSQL, Redis ou le storage Pulp
si tu utilises des volumes nommes.

## Commandes Pulp Utiles

Toutes les commandes ci-dessous utilisent le CLI installe dans `.venv` et la
configuration locale du projet `.pulp/cli.toml`.

Verifier le serveur:

```bash
.venv/bin/pulp --config .pulp/cli.toml status
```

Lister les taches:

```bash
.venv/bin/pulp --config .pulp/cli.toml task list
```

Voir les taches en cours:

```bash
.venv/bin/pulp --config .pulp/cli.toml --format json task list \
  | jq '.[] | select(.state == "running") | {pulp_href, name, state, started_at}'
```

Voir le detail d'une tache:

```bash
.venv/bin/pulp --config .pulp/cli.toml task show --href /pulp/api/v3/tasks/<task-id>/
```

Voir les progress reports d'une tache:

```bash
.venv/bin/pulp --config .pulp/cli.toml --format json task show --href /pulp/api/v3/tasks/<task-id>/ \
  | jq '.progress_reports'
```

Lister les remotes et repositories Debian:

```bash
.venv/bin/pulp --config .pulp/cli.toml deb remote list
.venv/bin/pulp --config .pulp/cli.toml deb repository list
```

Lister les remotes et repositories RPM:

```bash
.venv/bin/pulp --config .pulp/cli.toml rpm remote list
.venv/bin/pulp --config .pulp/cli.toml rpm repository list
```

Voir un repository precis:

```bash
.venv/bin/pulp --config .pulp/cli.toml deb repository show --name deb-debian-12-bookworm-amd64
.venv/bin/pulp --config .pulp/cli.toml rpm repository show --name rpm-rocky-9-baseos-x86_64
```

Lancer une sync manuelle:

```bash
.venv/bin/pulp --config .pulp/cli.toml deb repository sync --name deb-debian-12-bookworm-amd64
.venv/bin/pulp --config .pulp/cli.toml rpm repository sync --name rpm-rocky-9-baseos-x86_64 --sync-policy mirror_content_only
```

Lister les publications et distributions:

```bash
scripts/publications-list.sh
scripts/distributions-list.sh
.venv/bin/pulp --config .pulp/cli.toml deb publication list
.venv/bin/pulp --config .pulp/cli.toml deb distribution list
.venv/bin/pulp --config .pulp/cli.toml rpm publication list
.venv/bin/pulp --config .pulp/cli.toml rpm distribution list
```

Verifier une distribution exposee:

```bash
curl -k https://pulp.internal/pulp/content/apt/debian/12/bookworm/dev/
curl -k https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/dev/
```

Surveiller la taille du storage Pulp:

```bash
docker compose exec pulp_worker du -sh /var/lib/pulp
```

## Troubleshooting

Voir l'etat des services:

```bash
docker compose ps --all
```

Lire les logs de tous les services:

```bash
docker compose logs --no-color --tail=200
```

Lire les logs d'un service precis:

```bash
docker compose logs --no-color --tail=200 postgres
docker compose logs --no-color --tail=200 redis
docker compose logs --no-color --tail=200 migration_service
docker compose logs --no-color --tail=200 pulp_api
docker compose logs --no-color --tail=200 pulp_content
docker compose logs --no-color --tail=200 pulp_worker
docker compose logs --no-color --tail=200 pulp_web
```

Suivre les logs en continu:

```bash
docker compose logs -f pulp_api pulp_content pulp_worker
```

Verifier la configuration Compose rendue avec les variables `.env`:

```bash
docker compose --env-file .env -f compose.yaml config
```

Verifier que `yq` est la bonne implementation:

```bash
yq --version
# attendu: mikefarah/yq v4
```

Lister les repositories lus depuis le YAML:

```bash
yq '.repositories' config/repositories.yaml
```

Verifier les volumes montes par un service:

```bash
docker compose config --format json | jq '.services.migration_service.volumes'
docker compose config --format json | jq '.services.postgres.volumes'
docker compose config --format json | jq '.services.redis.volumes'
```

Verifier les permissions locales utiles en mode test Mac:

```bash
ls -ld ./srv ./srv/pulp ./srv/pulp/certs ./srv/pulp/storage 2>/dev/null || true
```

Verifier l'API quand les conteneurs sont demarres:

```bash
curl -k https://pulp.internal/pulp/api/v3/status/
```

Relancer proprement apres correction d'une erreur de configuration:

```bash
docker compose down
scripts/bootstrap.sh
```

Nettoyer les conteneurs sans supprimer les volumes de donnees:

```bash
docker compose down
```

Attention: `docker compose down -v` supprime les volumes Docker, donc les donnees
PostgreSQL/Redis/storage si tu utilises des volumes nommes en local.
