# pg_monitoring

PostgreSQL monitoring helpers, plus an offline TimescaleDB install bundle for isolated **Ubuntu** hosts.

## TimescaleDB offline packages (Ubuntu)

Pre-downloaded **TimescaleDB 2.29.1** packages for air-gapped Ubuntu installs:

- Ubuntu **22.04** (jammy) amd64
- Ubuntu **24.04** (noble) amd64

PostgreSQL majors covered: **16**, **17**, **18**.

```bash
# On the isolated Ubuntu host (PostgreSQL already installed):
sudo ./scripts/install_timescaledb_offline.sh --pg 16
```

Full steps: [docs/timescaledb-offline-install.md](docs/timescaledb-offline-install.md).

To refresh packages on a connected machine:

```bash
./scripts/download_timescaledb_offline.sh
```
