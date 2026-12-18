# Isolated DSH Verification Sandbox (as Code)

Lightweight, reproducible environments for verifying DeepSeek Harness Desktop (`@deepseek-ai/dsh-desktop`) on `emoon` **without polluting the host filesystem, user profile, or external network**.

Every target includes a zero-dependency loopback **Dummy API & Egress-Blocking Proxy** (`dummy-proxy.mjs`) so API round-trips can be verified offline without real credentials.

## Platform Matrix

| Platform | Isolation Mechanism | Network Isolation | Host FS Protection | Files |
|---|---|---|---|---|
| **Intel Linux (`linux/amd64`)** (required) | Slim OCI container (`ubuntu:24.04` + standalone `node` + `Xvfb`) or rootless `unshare` namespaces | `--network none` / private netns (loopback only) + proxy `403` | `--read-only` rootfs, `:ro` bind mounts, RAM-backed `tmpfs` | `linux/Dockerfile`, `linux/compose.yaml`, `linux/entrypoint.sh`, `linux/run-unshare.sh` |
| **arm64 macOS (`darwin/arm64`)** | Native Seatbelt (`sandbox-exec`) zero-VM sandbox + optional Lima (`vz` + Rosetta 2) | Kernel `(deny network*)` except `localhost:*` + proxy `403` | Kernel `(deny file-write*)` outside disposable temp dir | `macos/dsh-sandbox.sb`, `macos/run-sandbox.sh`, `macos/lima.yaml` |
| **Intel Windows (`windows/amd64`)** | Windows Sandbox micro-VM (`.wsb`) + PowerShell isolated profile runner | `<Networking>Disable</Networking>` + proxy `403` | Disposable micro-VM / `<ReadOnly>true</ReadOnly>` mount / temp `%USERPROFILE%` | `windows/dsh-sandbox.wsb`, `windows/bootstrap.ps1`, `windows/run-isolated.ps1` |

## Dummy API & Egress-Blocking Proxy (`dummy-proxy.mjs`)

Zero external dependencies (Node.js 18+ built-ins only). Automatically started on `127.0.0.1` by every launcher with `DEEPSEEK_BASE_URL`, `DEEPSEEK_API_KEY=dsh-sandbox-dummy-key`, `HTTP_PROXY`, `HTTPS_PROXY`, and `DSH_PRODUCT_ANALYTICS_OTLP_URL` pre-wired.

- `POST /v1/messages`, `POST /messages` — Emulates Anthropic/DeepSeek Messages API (SSE streaming and non-streaming JSON) with deterministic `[dsh-sandbox-ok]` replies.
- `POST /v1/chat/completions`, `POST /chat/completions` — Emulates OpenAI-compatible Chat Completions (SSE and JSON).
- `GET /v1/models`, `GET /models` — Returns mock DeepSeek model list.
- `POST /v1/logs`, `/v1/traces`, `/v1/metrics` — Absorbs OTLP telemetry (`200 {}`).
- `GET /healthz`, `GET /_sandbox/requests`, `POST /_sandbox/reset` — Health & redacted request log inspection.
- **Egress blocking**: Forward-proxy HTTP requests to external hosts and all `CONNECT` tunnels return `403 Forbidden` (configurable `--rewrite-hosts` defaults to `api.deepseek.com,deepseek.com` for HTTP emulation).

Run unit tests directly:

```sh
node --test env/dsh-sandbox/dummy-proxy.test.mjs
```

## Quickstart

### 1. Intel Linux (`linux/amd64`) — Docker / Podman Compose (Recommended)

```sh
# Smoke test (dummy proxy SSE/JSON, egress 403 block, read-only rootfs, Xvfb)
docker compose -f env/dsh-sandbox/linux/compose.yaml run --rm dsh-sandbox smoke

# Launch emoon against a read-only DSH checkout
EMOON_BIN=/abs/path/to/emoon.exe \
DSH_ROOT=/abs/path/to/deepseek-harness \
  docker compose -f env/dsh-sandbox/linux/compose.yaml run --rm dsh-sandbox run

# Interactive shell inside the isolated container
docker compose -f env/dsh-sandbox/linux/compose.yaml run --rm dsh-sandbox shell
```

#### Intel Linux — Zero-Docker (`unshare` namespaces)

```sh
bash env/dsh-sandbox/linux/run-unshare.sh smoke
EMOON_BIN=/abs/path/to/emoon.exe DSH_APP_DIR=/abs/path/to/dsh/apps/desktop \
  bash env/dsh-sandbox/linux/run-unshare.sh run
```

### 2. arm64 macOS (`darwin/arm64`)

```sh
# Zero-VM native Seatbelt sandbox (blocks writes outside tmpdir & external network)
bash env/dsh-sandbox/macos/run-sandbox.sh --smoke

# Launch native emoon inside Seatbelt sandbox
EMOON_BIN=/abs/path/to/emoon.exe DSH_APP_DIR=/abs/path/to/dsh/apps/desktop \
  bash env/dsh-sandbox/macos/run-sandbox.sh --run

# Optional: run the Intel Linux container on Apple Silicon via Lima + Rosetta 2
limactl start --name=emoon-dsh env/dsh-sandbox/macos/lima.yaml
limactl shell emoon-dsh podman build --platform=linux/amd64 -t emoon-dsh-sandbox \
  -f env/dsh-sandbox/linux/Dockerfile env/dsh-sandbox
```

### 3. Intel Windows (`windows/amd64`)

```powershell
# Isolated-profile smoke test (works on Windows Home & CI)
pwsh -File env/dsh-sandbox/windows/run-isolated.ps1 -Smoke

# Launch emoon in an isolated temporary profile
pwsh -File env/dsh-sandbox/windows/run-isolated.ps1 `
  -EmoonBin C:\path\to\emoon.exe `
  -DshAppDir C:\path\to\deepseek-harness\apps\desktop

# Full disposable micro-VM via Windows Sandbox (Windows 10/11 Pro/Enterprise)
start env\dsh-sandbox\windows\dsh-sandbox.wsb
```
