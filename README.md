# pg_monitoring

PostgreSQL monitoring helpers, plus an offline TimescaleDB install bundle for isolated hosts.

## TimescaleDB offline packages

Pre-downloaded **TimescaleDB 2.29.1** packages for air-gapped installs:

- Ubuntu 22.04 / 24.04 (amd64)
- Debian 12 (amd64)
- RHEL / Rocky / AlmaLinux 9 (x86_64)

PostgreSQL majors covered: **16**, **17**, **18**.

```bash
# On the isolated host (PostgreSQL already installed):
sudo ./scripts/install_timescaledb_offline.sh --pg 16
```

Full steps: [docs/timescaledb-offline-install.md](docs/timescaledb-offline-install.md).

To refresh packages on a connected machine:

```bash
./scripts/download_timescaledb_offline.sh
```
