# TimescaleDB offline (isolated host) install

Download TimescaleDB packages on a connected machine, transfer them to an air-gapped host, and install without internet access.

## Bundle contents

| Path | Description |
|------|-------------|
| `offline-packages/` | Pre-downloaded TimescaleDB **2.29.1** packages |
| `offline-packages/ubuntu-jammy/` | Ubuntu 22.04 amd64 (`.deb`) |
| `offline-packages/ubuntu-noble/` | Ubuntu 24.04 amd64 (`.deb`) |
| `offline-packages/debian-bookworm/` | Debian 12 amd64 (`.deb`) |
| `offline-packages/el9/` | RHEL / Rocky / AlmaLinux 9 x86_64 (`.rpm`) |
| `offline-packages/keys/` | Packagecloud GPG key |
| `scripts/download_timescaledb_offline.sh` | Re-fetch or refresh packages |
| `scripts/install_timescaledb_offline.sh` | Install on the isolated host |

Each distro directory includes `timescaledb-tools`, plus loader + extension packages for PostgreSQL **16**, **17**, and **18**.

## Prerequisites on the isolated host

- Matching OS/architecture (see table above)
- PostgreSQL of the chosen major version already installed (server + contrib)
- Root / sudo access

TimescaleDB packages depend on PostgreSQL; this bundle does **not** include PostgreSQL itself. Install PostgreSQL from your OS media or an offline PGDG mirror first.

## Transfer

From a connected machine (this repo, after packages are present):

```bash
tar -C . -czf timescaledb-offline-2.29.1.tar.gz \
  offline-packages \
  scripts/download_timescaledb_offline.sh \
  scripts/install_timescaledb_offline.sh \
  docs/timescaledb-offline-install.md
```

Copy `timescaledb-offline-2.29.1.tar.gz` to the isolated host (USB, approved file transfer, etc.), then:

```bash
tar -xzf timescaledb-offline-2.29.1.tar.gz
cd <extracted-dir>
```

## Install on the isolated host

```bash
chmod +x scripts/install_timescaledb_offline.sh
sudo ./scripts/install_timescaledb_offline.sh --pg 16
```

Use `--pg 17` or `--pg 18` to match your PostgreSQL major. Point at a custom path with `--dir /path/to/offline-packages`.

Manual install (example for Ubuntu/Debian PG16):

```bash
sudo dpkg -i offline-packages/ubuntu-jammy/timescaledb-tools_*.deb \
  offline-packages/ubuntu-jammy/timescaledb-2-loader-postgresql-16_*.deb \
  offline-packages/ubuntu-jammy/timescaledb-2-postgresql-16_*.deb
sudo apt-get -y -f install   # only if dpkg reports missing OS deps already on the host
```

RHEL/Rocky 9:

```bash
sudo dnf -y localinstall offline-packages/el9/timescaledb-tools-*.rpm \
  offline-packages/el9/timescaledb-2-loader-postgresql-16-*.rpm \
  offline-packages/el9/timescaledb-2-postgresql-16-*.rpm
```

## Enable the extension

```bash
sudo timescaledb-tune --quiet --yes
sudo systemctl restart postgresql   # or postgresql-16 / postgresql-17 / postgresql-18
sudo -u postgres psql -c "CREATE EXTENSION IF NOT EXISTS timescaledb;"
```

Confirm:

```sql
SELECT extversion FROM pg_extension WHERE extname = 'timescaledb';
```

## Refresh the download set

On a connected machine:

```bash
# defaults: TimescaleDB 2.29.1, tools 0.19.0, PG 16/17/18, jammy/noble/bookworm/el9
./scripts/download_timescaledb_offline.sh

# example: only Ubuntu 24.04 + PG16
DISTROS=ubuntu-noble PG_VERSIONS=16 ./scripts/download_timescaledb_offline.sh
```

## Notes

- Community / TSL packages from Packagecloud (`timescaledb-2-postgresql-*`). Review [TimescaleDB licensing](https://docs.timescale.com/about/latest/timescaledb-editions/) for your use case.
- If `dpkg`/`dnf` reports missing shared libraries, install those from your OS offline media; they are not TimescaleDB-specific.
- Source: [Packagecloud timescale/timescaledb](https://packagecloud.io/timescale/timescaledb) and [self-hosted install docs](https://docs.timescale.com/self-hosted/latest/install/installation-linux/).
