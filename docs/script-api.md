# script-api

Linux REST service that:

1. Runs **allowlisted** bash scripts under `SCRIPT_DIR`
2. Serves **allowlisted** `*.go` source files under `GO_DIR`
3. Copies **allowlisted** `*.gz` files under `GZ_DIR` to the client (binary download)

It does **not** accept arbitrary shell commands or arbitrary filesystem paths.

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
export GO_DIR="$(pwd)/cmd/script-api"
export GZ_DIR="$(pwd)/gz"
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
| `GET` | `/go` | yes | List `*.go` in `GO_DIR` |
| `GET` | `/go/{name}` | yes | Fetch contents of `name` |
| `GET` | `/gz` | yes | List `*.gz` in `GZ_DIR` |
| `GET` | `/gz/{name}` | yes | Copy/download `name` as `application/gzip` |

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

curl -s -H "Authorization: Bearer $API_TOKEN" \
  http://127.0.0.1:8080/go

curl -s -H "Authorization: Bearer $API_TOKEN" \
  http://127.0.0.1:8080/go/main.go

curl -s -H "Authorization: Bearer $API_TOKEN" \
  http://127.0.0.1:8080/gz

curl -s -H "Authorization: Bearer $API_TOKEN" \
  -o sample.txt.gz \
  http://127.0.0.1:8080/gz/sample.txt.gz
```

Script success response:

```json
{
  "script": "echo.sh",
  "exit_code": 0,
  "stdout": "hi from host ...",
  "stderr": "",
  "duration": "12ms"
}
```

Go file response:

```json
{
  "name": "main.go",
  "size_bytes": 1234,
  "content": "package main\n..."
}
```

Gz list response:

```json
{
  "files": [
    { "name": "sample.txt.gz", "size_bytes": 42 }
  ]
}
```

`GET /gz/{name}` returns the raw gzip bytes (`Content-Type: application/gzip`) with
`Content-Disposition: attachment` so clients can save a copy of the file.

Non-zero exit → HTTP `409`. Timeout → HTTP `504` with `"timed_out": true`.
Missing `.go` / `.gz` → HTTP `404`. Oversized `.gz` → HTTP `413`.

## Security model

- Only files that live **directly** in `SCRIPT_DIR` / `GO_DIR` / `GZ_DIR` (no subdirs, no `../`)
- Names must match `^[A-Za-z0-9][A-Za-z0-9._-]*\.(sh|go|gz)$`
- Scripts must be executable; Go / gz files are read-only
- `API_TOKEN` required; default bind is `127.0.0.1`
- Blocks dangerous env overrides (`PATH`, `LD_PRELOAD`, `BASH*`, …)
- Concurrent-run limit, per-run timeout, stdout/stderr and file size caps
- Prefer systemd hardening (`deploy/script-api.service`) and a reverse proxy if exposed

## Environment

| Variable | Default | Meaning |
|----------|---------|---------|
| `API_TOKEN` | *(required)* | Shared secret |
| `LISTEN_ADDR` | `127.0.0.1:8080` | Bind address |
| `SCRIPT_DIR` | `./scripts` | Allowlisted script directory |
| `GO_DIR` | `./cmd/script-api` | Allowlisted Go source directory |
| `GZ_DIR` | `./gz` | Allowlisted `.gz` directory |
| `SCRIPT_TIMEOUT_SEC` | `60` | Kill script after N seconds |
| `MAX_CONCURRENT` | `4` | Parallel runs |
| `MAX_OUTPUT_BYTES` | `1048576` | Cap per stdout/stderr stream |
| `MAX_GO_FILE_BYTES` | `1048576` | Max readable `.go` file size |
| `MAX_GZ_FILE_BYTES` | `536870912` | Max downloadable `.gz` file size (512 MiB) |

## systemd

See `deploy/script-api.service` and `deploy/script-api.env.example`.
