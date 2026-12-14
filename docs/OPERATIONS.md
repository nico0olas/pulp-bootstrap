# Exploitation Pulp

Cette infra expose Pulp sur `https://pulp.internal` avec Docker Compose et des
donnees persistantes sous `/srv/pulp`.

Le principe d'exploitation est de synchroniser completement des repositories
APT/RPM upstream dans Pulp, puis de separer clairement trois objets:

- le repository Pulp, qui contient les versions synchronisees;
- la publication, qui fige une version precise du repository;
- la distribution, qui expose une publication a une URL consommable par les
  clients `apt`, `dnf` ou `yum`.

Les distributions sont utilisees comme points d'entree stables. Elles peuvent
porter des noms libres comme `dev`, `pre-prod`, `prod`, `baseos-valid` ou
`validation-2026-06`. Une distribution nommee peut donc jouer le role de
snapshot: elle garde une URL et une reference vers une publication precise. La
promotion consiste simplement a faire pointer une autre distribution vers cette
meme publication validee.

## Installation Initiale

Prerequis sur la VM Ubuntu 24.04:

```bash
sudo apt update
sudo apt install -y docker.io docker-compose-plugin python3 python3-venv jq curl openssl
sudo usermod -aG docker "$USER"
```

Installer aussi `yq` v4, implementation mikefarah/yq. Les scripts refusent le
wrapper Python `yq`, qui n'a pas la meme syntaxe.

Sur macOS:

```bash
brew install yq
```

Sur Linux, utiliser le paquet officiel mikefarah/yq v4 ou ton depot interne.

Preparer le DNS interne:

```text
pulp.internal -> IP de la VM Pulp
```

Installer le certificat TLS signe par la CA interne:

```bash
sudo mkdir -p /srv/pulp/certs
sudo install -m 0644 tls.crt /srv/pulp/certs/tls.crt
sudo install -m 0600 tls.key /srv/pulp/certs/tls.key
```

Demarrer Pulp:

```bash
cp .env.example .env
chmod 600 .env
# Editer .env et remplacer les valeurs change-me-*.
scripts/bootstrap.sh
```

Le script verifie que `.env` existe, controle que les variables requises sont
definies, prepare les dossiers sous `/srv/pulp`, valide `compose.yaml`, puis
demarre les services.

Installer et configurer le CLI Pulp:

```bash
scripts/cli-install.sh
```

Le CLI est installe dans un environnement virtuel Python local (`.venv` par
defaut, ou `PULP_VENV_DIR` si defini). Sa configuration est ecrite dans
`.pulp/cli.toml` par defaut (`PULP_CLI_CONFIG` si defini), pas dans la
configuration utilisateur globale. Les scripts chargent automatiquement ce venv
et cette config via `scripts/lib.sh`.

Pour un certificat auto-signe de lab, `PULP_CLI_VERIFY_SSL=false` evite l'erreur
`CERTIFICATE_VERIFY_FAILED`. En production, installe la CA interne dans
l'environnement du CLI et utilise `PULP_CLI_VERIFY_SSL=true`.

Verifier l'API:

```bash
curl https://pulp.internal/pulp/api/v3/status/
.venv/bin/pulp --config .pulp/cli.toml status
```

## Creation des Repositories

La source de verite des repositories est `config/repositories.yaml`. Les scripts
la lisent avec `yq` v4. Ne modifie pas `scripts/lib.sh` pour ajouter un depot.

Creer les remotes/repositories initiaux:

```bash
scripts/repos-create.sh
```

Repositories APT crees:

- `deb-debian-12-bookworm-amd64`
- `deb-debian-12-bookworm-updates-amd64`
- `deb-debian-12-bookworm-security-amd64`
- `deb-ubuntu-22.04-jammy-amd64`
- `deb-ubuntu-22.04-jammy-updates-amd64`
- `deb-ubuntu-22.04-jammy-security-amd64`
- `deb-ubuntu-24.04-noble-amd64`
- `deb-ubuntu-24.04-noble-updates-amd64`
- `deb-ubuntu-24.04-noble-security-amd64`

Repositories RPM crees:

- `rpm-rocky-9-baseos-x86_64`
- `rpm-rocky-9-appstream-x86_64`
- `rpm-rocky-9-extras-x86_64`
- `rpm-rocky-9-crb-x86_64`

Tous les remotes utilisent `policy=immediate` pour que les distributions
publiees soient completes meme si l'upstream supprime ensuite des paquets.

## Sync, Distribution et Promotion

Les scripts fournis sont des aides pour les operations courantes de cette infra.
Ils gardent les commandes repetitives simples, mais ils ne couvrent pas toutes
les options de Pulp. Pour un comportement specifique, utilise directement le CLI
Pulp:

```bash
.venv/bin/pulp --config .pulp/cli.toml --help
.venv/bin/pulp --config .pulp/cli.toml rpm publication create --help
.venv/bin/pulp --config .pulp/cli.toml rpm distribution create --help
```

### Roles des Scripts

Setup initial:

| Script | Role | Equivalent CLI principal |
| --- | --- | --- |
| `bootstrap.sh` | Prepare les dossiers, valide Compose, demarre Pulp. | `docker compose config`, `docker compose up -d` |
| `cli-install.sh` | Installe/configure le CLI Pulp local. | `pulp config create --location .pulp/cli.toml ...` |
| `repos-create.sh` | Cree ou met a jour les remotes/repositories du YAML. | `pulp deb/rpm remote create/update`, `pulp deb/rpm repository create/update` |
| `repos-sync.sh` | Synchronise les repositories declares. | `pulp deb repository sync`, `pulp rpm repository sync --sync-policy ...` |

Administration quotidienne:

| Script | Role | Equivalent CLI principal |
| --- | --- | --- |
| `repos-list.sh` | Liste les repositories declares. | Lecture de `config/repositories.yaml` |
| `publication-create.sh` | Cree une publication depuis un repository/version. | `pulp deb/rpm publication create --repository ... [--version ...]` |
| `distribution-create.sh` | Cree ou met a jour une distribution depuis une publication. | `pulp deb/rpm distribution create/update --publication ...` |
| `promote.sh` | Pointe une distribution cible libre vers la publication d'une distribution source. | `pulp deb/rpm distribution show`, puis `distribution create/update --publication ...` |
| `publications-list.sh` | Liste les publications Pulp. | `pulp deb/rpm publication list` |
| `distributions-list.sh` | Liste les distributions exposees aux clients. | `pulp deb/rpm distribution list` |

Synchroniser tous les repositories:

```bash
scripts/repos-sync.sh
```

Creer une distribution pour un repository precis:

```bash
DISTRIBUTION=baseos-valid
scripts/repos-list.sh

# Ajoute --version <numero> pour publier une version precise.
PUB_HREF="$(
  scripts/publication-create.sh --repo rpm-rocky-9-baseos-x86_64 \
    | awk -F ': ' '/^Publication:/ { print $2 }'
)"

scripts/distribution-create.sh "$DISTRIBUTION" \
  --repo rpm-rocky-9-baseos-x86_64 \
  --publication "$PUB_HREF"
```

Le script cree ou met a jour une distribution pour une publication existante.
Il ne cree pas la publication lui-meme.

Pour un autre repository, cree d'abord une publication pour ce repository, puis
repasse son `pulp_href` a `--publication`.

Lister toutes les publications disponibles depuis Pulp:

```bash
scripts/publications-list.sh
```

Lister les distributions exposees:

```bash
scripts/distributions-list.sh
```

Le listing affiche le `Name` complet Pulp et le `Short name`. Pour les scripts
d'aide, utilise de preference le `Short name`; le `Name` complet reste accepte
quand tu veux copier exactement l'objet Pulp.

Les publications et distributions sont lues directement depuis Pulp. Aucun
manifeste local n'est utilise comme source de verite.

Promouvoir un repository vers une autre distribution:

```bash
scripts/promote.sh rpm-rocky-9-baseos-x86_64 baseos-valid dev
scripts/promote.sh rpm-rocky-9-baseos-x86_64 baseos-valid pre-prod
scripts/promote.sh rpm-rocky-9-baseos-x86_64 rpm-rocky-9-baseos-x86_64-baseos-valid client-a
```

Le nom cible est libre. `dev`, `staging` et `prod` sont seulement des
conventions utiles, pas des valeurs imposees par le script.

Rollback:

```bash
scripts/promote.sh rpm-rocky-9-baseos-x86_64 baseos-previous prod
```

Changer une distribution ne relance pas les conteneurs Pulp.

## Configuration Clients

APT Debian 12 bookworm:

```bash
cat >/etc/apt/sources.list.d/pulp-bookworm.list <<'EOF'
deb https://pulp.internal/pulp/content/apt/debian/12/bookworm/prod/ bookworm main contrib non-free non-free-firmware
deb https://pulp.internal/pulp/content/apt/debian/12/bookworm-updates/prod/ bookworm-updates main contrib non-free non-free-firmware
deb https://pulp.internal/pulp/content/apt/debian/12/bookworm-security/prod/ bookworm-security main contrib non-free non-free-firmware
EOF
apt update
```

APT Ubuntu 24.04 noble:

```bash
cat >/etc/apt/sources.list.d/pulp-noble.list <<'EOF'
deb https://pulp.internal/pulp/content/apt/ubuntu/24.04/noble/prod/ noble main restricted universe multiverse
deb https://pulp.internal/pulp/content/apt/ubuntu/24.04/noble-updates/prod/ noble-updates main restricted universe multiverse
deb https://pulp.internal/pulp/content/apt/ubuntu/24.04/noble-security/prod/ noble-security main restricted universe multiverse
EOF
apt update
```

DNF Rocky 9:

```ini
[pulp-rocky-9-baseos]
name=Pulp Rocky 9 BaseOS
baseurl=https://pulp.internal/pulp/content/rpm/rocky/9/BaseOS/prod/
enabled=1
gpgcheck=1

[pulp-rocky-9-appstream]
name=Pulp Rocky 9 AppStream
baseurl=https://pulp.internal/pulp/content/rpm/rocky/9/AppStream/prod/
enabled=1
gpgcheck=1

[pulp-rocky-9-extras]
name=Pulp Rocky 9 Extras
baseurl=https://pulp.internal/pulp/content/rpm/rocky/9/extras/prod/
enabled=1
gpgcheck=1

[pulp-rocky-9-crb]
name=Pulp Rocky 9 CRB
baseurl=https://pulp.internal/pulp/content/rpm/rocky/9/CRB/prod/
enabled=1
gpgcheck=1
```

Ensuite:

```bash
dnf clean all
dnf makecache
```

La CA interne doit etre installee dans le trust store des clients.

## Sauvegarde

La procedure d'upgrade ne sauvegarde pas les repositories complets. Ils peuvent
peser plusieurs centaines de Go ou plusieurs To, et un upgrade applicatif Pulp
ne doit normalement pas modifier les paquets deja stockes.

Avant un upgrade, sauvegarder au minimum:

- PostgreSQL;
- `.env`;
- `compose.yaml`, `config/`, `scripts/`, `docs/`;
- les certificats et cles sous `PULP_CERTS_DIR`.

Pour la procedure detaillee, voir `docs/UPGRADE.md`.

Le storage Pulp peut etre protege par snapshot disque/storage si tu veux une
securite supplementaire, mais il n'est pas copie par le workflow applicatif.

## Upgrade

Les versions Docker sont figees dans `.env.example`. En production, reporte les
memes valeurs dans `.env` et evite les tags flottants `stable` ou `latest`.

La procedure simplifiee est documentee dans `docs/UPGRADE.md`.

## Operations Courantes

Voir les services:

```bash
docker compose ps
docker compose logs -f pulp_api pulp_content pulp_worker
```

Scaler les workers pour des syncs lourdes:

```bash
docker compose up -d --scale pulp_worker=4
```

Arreter:

```bash
docker compose down
```

Ne pas utiliser `docker compose down -v`, qui supprimerait des volumes Docker si
tu en ajoutes plus tard.

## Notes de Securite

- Ne commiter jamais `.env`.
- Remplacer les placeholders `change-me-*` dans `.env` avant le premier demarrage.
- Distribuer la CA interne aux clients avant `apt update` ou `dnf makecache`.
- La signature des metadonnees APT/RPM est prevue pour une phase suivante.
- Pour des repos prives, ajouter auth/RBAC/content guards avant exposition.
