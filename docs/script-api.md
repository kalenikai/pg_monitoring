# script-api

Linux REST service that runs **allowlisted** bash scripts under a configured directory.

It does **not** accept arbitrary shell commands. Clients pick a `.sh` file that already
exists in `SCRIPT_DIR`, optionally pass args/env, and receive stdout/stderr/exit code.

## Build

```bash
cd cmd/script-api
go test ./...
go build -o ../../bin/script-api .
```

## Run

```bash
export API_TOKEN="$(openssl rand -hex 24)"
export SCRIPT_DIR="$(pwd)/scripts/examples"
export LISTEN_ADDR="127.0.0.1:8080"
chmod +x scripts/examples/*.sh
./bin/script-api
```

## API

| Method | Path | Auth | Description |
|--------|------|------|-------------|
| `GET` | `/health` | no | Liveness |
| `GET` | `/scripts` | yes | List `*.sh` in `SCRIPT_DIR` |
| `POST` | `/scripts/{name}/run` | yes | Run script `name` |

Auth: `Authorization: Bearer <API_TOKEN>` or `X-API-Token: <API_TOKEN>`.

### Run body (JSON, optional)

```json
{
  "args": ["arg1", "arg2"],
  "env": { "GREETING": "hola" }
}
```

### Examples

```bash
curl -s http://127.0.0.1:8080/health

curl -s -H "Authorization: Bearer $API_TOKEN" \
  http://127.0.0.1:8080/scripts

curl -s -H "Authorization: Bearer $API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"args":["world"],"env":{"GREETING":"hi"}}' \
  http://127.0.0.1:8080/scripts/echo.sh/run
```

Success response:

```json
{
  "script": "echo.sh",
  "exit_code": 0,
  "stdout": "hi from host ...",
  "stderr": "",
  "duration": "12ms"
}
```

Non-zero exit → HTTP `409`. Timeout → HTTP `504` with `"timed_out": true`.

## Security model

- Only scripts that live **directly** in `SCRIPT_DIR` (no subdirs, no `../`)
- Name must match `^[A-Za-z0-9][A-Za-z0-9._-]*\.sh$` and be executable
- `API_TOKEN` required; default bind is `127.0.0.1`
- Blocks dangerous env overrides (`PATH`, `LD_PRELOAD`, `BASH*`, …)
- Concurrent-run limit, per-run timeout, stdout/stderr size cap
- Prefer systemd hardening (`deploy/script-api.service`) and a reverse proxy if exposed

## Environment

| Variable | Default | Meaning |
|----------|---------|---------|
| `API_TOKEN` | *(required)* | Shared secret |
| `LISTEN_ADDR` | `127.0.0.1:8080` | Bind address |
| `SCRIPT_DIR` | `./scripts` | Allowlisted script directory |
| `SCRIPT_TIMEOUT_SEC` | `60` | Kill script after N seconds |
| `MAX_CONCURRENT` | `4` | Parallel runs |
| `MAX_OUTPUT_BYTES` | `1048576` | Cap per stdout/stderr stream |

## systemd

See `deploy/script-api.service` and `deploy/script-api.env.example`.
