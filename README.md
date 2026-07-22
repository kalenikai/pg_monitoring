# pg_monitoring

PostgreSQL monitoring script with a systemd timer for Linux servers.

## Files

- `scripts/pg_monitoring.sh` - shell script executed by systemd.
- `systemd/pg-monitoring.service` - one-shot systemd service that starts the shell script.
- `systemd/pg-monitoring.timer` - systemd timer that runs the service every 5 minutes.
- `config/pg_monitoring.env.example` - optional environment configuration.

## Install on a Linux server

Run these commands as root, or prefix them with `sudo`:

```sh
install -m 0755 scripts/pg_monitoring.sh /usr/local/bin/pg_monitoring.sh

mkdir -p /etc/pg_monitoring
install -m 0644 config/pg_monitoring.env.example /etc/pg_monitoring/pg_monitoring.env

install -m 0644 systemd/pg-monitoring.service /etc/systemd/system/pg-monitoring.service
install -m 0644 systemd/pg-monitoring.timer /etc/systemd/system/pg-monitoring.timer

systemctl daemon-reload
systemctl enable --now pg-monitoring.timer
```

The script writes to `/var/log/pg_monitoring.log` by default. Edit
`/etc/pg_monitoring/pg_monitoring.env` if your `psql` path, database name, user,
or log path differs.

If you want the service to run as the local `postgres` OS user, add these lines
under `[Service]` in `/etc/systemd/system/pg-monitoring.service`:

```ini
User=postgres
Group=postgres
```

Then create the log file with ownership that matches the service user:

```sh
touch /var/log/pg_monitoring.log
chown postgres:postgres /var/log/pg_monitoring.log
chmod 0640 /var/log/pg_monitoring.log
```

## Manage the timer

```sh
# Check timer schedule and last run
systemctl list-timers pg-monitoring.timer

# Run the script immediately through systemd
systemctl start pg-monitoring.service

# View service logs
journalctl -u pg-monitoring.service

# Stop scheduled runs
systemctl disable --now pg-monitoring.timer
```

To change the interval, edit `OnUnitActiveSec` in
`/etc/systemd/system/pg-monitoring.timer`, then reload and restart the timer:

```sh
systemctl daemon-reload
systemctl restart pg-monitoring.timer
```
