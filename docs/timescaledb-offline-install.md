# TimescaleDB offline install (Ubuntu isolated host)

Download TimescaleDB packages on a connected machine, transfer them to an air-gapped **Ubuntu** host, and install without internet access.

## Bundle contents

| Path | Description |
|------|-------------|
| `offline-packages/ubuntu-jammy/` | Ubuntu **22.04** amd64 (`.deb`) |
| `offline-packages/ubuntu-noble/` | Ubuntu **24.04** amd64 (`.deb`) |
| `offline-packages/keys/` | Packagecloud GPG key |
| `scripts/download_timescaledb_offline.sh` | Re-fetch or refresh packages |
| `scripts/install_timescaledb_offline.sh` | Install on the isolated host |

Each Ubuntu directory includes `timescaledb-tools`, plus loader + extension packages for PostgreSQL **16**, **17**, and **18** (TimescaleDB **2.29.1**).

## Prerequisites on the isolated host

- Ubuntu 22.04 (jammy) or 24.04 (noble), amd64
- PostgreSQL of the chosen major version already installed (`postgresql-16` / `17` / `18`)
- Root / sudo access

This bundle does **not** include PostgreSQL itself. Install PostgreSQL from Ubuntu media or an offline PGDG mirror first.

## Transfer

```bash
tar -C . -czf timescaledb-offline-ubuntu-2.29.1.tar.gz \
  offline-packages \
  scripts/download_timescaledb_offline.sh \
  scripts/install_timescaledb_offline.sh \
  docs/timescaledb-offline-install.md
```

Copy the tarball to the isolated host, then extract it.

## Install on the isolated Ubuntu host

```bash
chmod +x scripts/install_timescaledb_offline.sh
sudo ./scripts/install_timescaledb_offline.sh --pg 16
```

Use `--pg 17` or `--pg 18` to match your PostgreSQL major.

Manual install (Ubuntu 22.04 + PG16 example):

```bash
sudo dpkg -i offline-packages/ubuntu-jammy/timescaledb-tools_*.deb \
  offline-packages/ubuntu-jammy/timescaledb-2-loader-postgresql-16_*.deb \
  offline-packages/ubuntu-jammy/timescaledb-2-postgresql-16_*.deb
```

Ubuntu 24.04: use `offline-packages/ubuntu-noble/` instead.

## Enable the extension

```bash
sudo timescaledb-tune --quiet --yes
sudo systemctl restart postgresql
sudo -u postgres psql -c "CREATE EXTENSION IF NOT EXISTS timescaledb;"
```

Confirm:

```sql
SELECT extversion FROM pg_extension WHERE extname = 'timescaledb';
```

## Refresh packages (connected machine)

```bash
# default: Ubuntu 22.04 + 24.04, PG 16/17/18
./scripts/download_timescaledb_offline.sh

# only Ubuntu 24.04 + PG16
DISTROS=ubuntu-noble PG_VERSIONS=16 ./scripts/download_timescaledb_offline.sh
```

Other distros (`debian-bookworm`, `el9`) remain available via `DISTROS=...` if needed.

## Notes

- Community / TSL packages from Packagecloud (`timescaledb-2-postgresql-*`). Review [TimescaleDB licensing](https://docs.timescale.com/about/latest/timescaledb-editions/) for your use case.
- If `dpkg` reports missing shared libraries, install those from Ubuntu offline media.
- Source: [Packagecloud timescale/timescaledb](https://packagecloud.io/timescale/timescaledb) and [self-hosted install docs](https://docs.timescale.com/self-hosted/latest/install/installation-linux/).
