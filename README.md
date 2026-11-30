# homebase-matter

Matter protocol sidecar for the [Localitas Homebase](https://github.com/localitas/localitas-app-homebase) app.

Part of the [Localitas](https://github.com/localitas) platform — a self-hosted, privacy-first personal computing system.

## What it does

`homebase-matter` is a lightweight Python REST server that bridges the Homebase Go app to the [python-matter-server](https://github.com/home-assistant-libs/python-matter-server) SDK. It handles:

- **Commissioning** — pair new Matter devices using their setup code (QR or manual)
- **Decommissioning** — remove devices from the Matter fabric
- **Device listing** — enumerate all paired devices and their supported clusters
- **Live state** — read current attribute values (on/off, brightness, temperature, lock state, etc.)
- **Commands** — send cluster commands (Toggle, MoveToLevel, SetpointRaiseLower, LockDoor, etc.)

The Homebase app talks to this sidecar over HTTP at its `--sidecar-url` (default `http://localhost:9222`), with a bearer token. If the sidecar is unavailable, Homebase degrades gracefully — the UI still works but device control is disabled.

## Architecture

```
Homebase UI (browser)
      │
      ▼
localitas-app-homebase  (Go, port auto-assigned)
      │  HTTP REST
      ▼
localitas-app-homebase-matter  (Python, port 9222)   ◄── this repo
      │  WebSocket
      ▼
python-matter-server  (subprocess, Unix socket)
      │  Matter over IP / BLE
      ▼
Matter devices (lights, locks, thermostats, …)
```

## API

All endpoints are consumed by the Go `SidecarClient` in `localitas-app-homebase`.

| Method | Path | Scope | Description |
|--------|------|-------|-------------|
| `GET` | `/health` | none | Health check — `200 ok:true` when bridge is ready |
| `POST` | `/commission` | write | Commission a device by setup code |
| `DELETE` | `/commission/{node_id}` | write | Remove a device from the fabric |
| `GET` | `/devices` | read | List all commissioned devices |
| `GET` | `/devices/{node_id}` | read | Get live cluster state for a device |
| `POST` | `/devices/{node_id}/command` | write | Send a cluster command to a device |

### Authentication

Every route except `/health` needs `Authorization: Bearer <token>` with at least the scope in the table (`admin > write > read`). The sidecar accepts two kinds of token:

- **Core's API token** — the token the sidecar was started with (see `--token`). It counts as admin; Homebase's own background work (the HomeKit bridge) calls with it.
- **A core-signed identity token** — base64url JSON claims and an Ed25519 signature, verified with `LOCALITAS_IDENTITY_PUBLIC_KEY` or the key core serves at `GET /api/auth/identity/public-key`. It must carry a `user_id` and an unexpired `exp`; its `permission` claim is the scope.

A missing or invalid token gets `401`; a token below the route's scope gets `403`.

### Commission request

```json
POST /commission
{ "setup_code": "MT:Y.K9042C00KA0648G00" }
```

```json
{ "node_id": 1, "vendor": "IKEA", "model": "TRADFRI bulb", "clusters": ["OnOff", "LevelControl"] }
```

### Command request

```json
POST /devices/1/command
{ "cluster": "OnOff", "command": "Toggle", "arguments": {} }
```

```json
POST /devices/1/command
{ "cluster": "LevelControl", "command": "MoveToLevel", "arguments": { "level": 128, "transitionTime": 10 } }
```

## Development

The sidecar is a [uv](https://docs.astral.sh/uv/) project. `pyproject.toml` pins every direct dependency exactly (`==`), test tools sit in the `dev` group, and `uv.lock` pins every package, direct and indirect, with the hash of each file, for macOS on arm64 and x86_64 (and Linux, for the Docker image). To change a dependency, edit its pin, run `uv lock`, and commit both files. `make install` runs `uv sync --frozen`, which installs exactly what the lock says.

A Localitas release carries this directory at a named commit (core's `make release-package`) and installs it on the user's Mac with `uv sync --frozen --no-dev`.

### macOS (native, recommended for dev)

Matter commissioning over BLE does not work on macOS. However, already-paired IP devices work fine, and **stub mode** (no real SDK needed) lets you develop the UI without any hardware.

```bash
git clone https://github.com/localitas/localitas-app-homebase-matter.git ~/localitas-app-homebase-matter

# Run natively (uv sync --frozen installs the locked dependencies into .venv)
cd ~/localitas-app-homebase-matter
make dev
```

Or start it automatically as part of the full dev cluster:

```bash
cd ~/localitas
make dev-core   # starts everything including this sidecar on port 9222
```

### Linux (full Matter commissioning)

On Linux the sidecar can commission devices over BLE and mDNS. Run as a privileged container with host networking:

```bash
docker build -t homebase-matter .

docker run -d \
  --name homebase-matter \
  --network host \
  --privileged \
  -e LOCALITAS_API_TOKEN \
  -e CORE_URL=http://localhost:8090 \
  -v ~/.localitas/homebase/matter:/data/matter \
  homebase-matter
```

The container needs core's API token (`LOCALITAS_API_TOKEN`); `CORE_URL` is where it fetches core's identity public key (default `http://localhost:8090`).

`--network=host` is required for mDNS multicast (device discovery). `--privileged` is required for BLE access.

### Stub mode

If `python-matter-server` is not installed, the sidecar runs in **stub mode**: all endpoints respond with plausible fake data. This lets you develop and test the Homebase UI without real Matter hardware or the full SDK build.

```bash
# Only the lightweight deps (no matter SDK), at their locked versions
uv venv /tmp/matter-stub --python 3.12.8
uv pip install --python /tmp/matter-stub/bin/python fastapi==0.138.1 uvicorn==0.49.0 pydantic==2.13.4 pyyaml==6.0.3

/tmp/matter-stub/bin/python main.py --listen 127.0.0.1:9222 --token "$LOCALITAS_API_TOKEN"
# → WARNING: python-matter-server not installed — running in stub mode
```

## Configuration

| Flag | Default | Description |
|------|---------|-------------|
| `--listen` | `127.0.0.1:9222` | TCP address to listen on (`:9222` for every interface, as in the container) |
| `--storage` | `~/.localitas/homebase/matter` | Directory for Matter fabric data (node credentials, ACLs) |
| `--log-level` | `info` | Log verbosity: `debug`, `info`, `warning`, `error` |
| `--token` | `$LOCALITAS_API_TOKEN`, else `core.auth.api_token` in `~/.localitas/config-core.yaml` | Core's API token, used to verify callers and to fetch core's identity public key. The sidecar refuses to start without one. |

## Matter cluster support

The following clusters are mapped by name in commands:

| Name | Cluster ID | Typical use |
|------|-----------|-------------|
| `OnOff` | 6 | Lights, switches, outlets |
| `LevelControl` | 8 | Dimmer lights, fans |
| `ColorControl` | 768 | Color bulbs |
| `Thermostat` | 513 | HVAC, climate |
| `DoorLock` | 257 | Smart locks |
| `WindowCovering` | 258 | Blinds, shades |
| `FanControl` | 514 | Fans |

## Testing

```bash
make test
```

Tests run in stub mode — no Matter hardware or SDK required.

## Release

Every push to `main` runs the tests and publishes a GitHub release (`v0.1.<commits>.<timestamp>`) carrying `localitas-matter.tar.gz`: the committed tree under `localitas-matter/`, built by `make build-release`. The `localitas-matter` formula in [localitas-homebrew-tap](https://github.com/localitas/localitas-homebrew-tap) installs that tree into `libexec`; the tap is being retired, since Localitas releases now carry the sidecar (see Development).

After a release, point the formula at it and commit the tap:

```bash
make release-update-formula            # latest release; TAG=vX.Y.Z for another
```

It downloads the published asset and writes its version and sha256 into `../localitas-homebrew-tap/Formula/localitas-matter.rb` (`HOMEBREW_FORMULA=` for another path).

## Platform notes

| Feature | macOS | Linux |
|---------|-------|-------|
| IP-connected devices | ✅ | ✅ |
| BLE commissioning | ❌ | ✅ (privileged) |
| mDNS discovery | ✅ | ✅ (host network) |
| Stub mode (no SDK) | ✅ | ✅ |

## License

MIT
