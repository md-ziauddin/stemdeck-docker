# stemdeck-docker

Docker Compose setup for running [StemDeck](https://github.com/stemdeckapp/stemdeck) in a container with **NVIDIA GPU (CUDA)** acceleration, keeping all runtime prerequisites inside the image instead of installing them on your host system.

## What Runs Inside the Container

Using the official `ghcr.io/stemdeckapp/stemdeck` image (tested with `0.23.2`), all runtime dependencies are self-contained:

- Python 3.12 virtual environment with CUDA-enabled PyTorch (`torch 2.6.0+cu124`)
- FFmpeg (`7.1.6`, built with Chromaprint) and `ffprobe`
- Deno (`2.9.6`, used by `yt-dlp` when online sources are enabled)
- StemDeck web UI & API on `http://localhost:8743`

Nothing related to StemDeck, Python, PyTorch, FFmpeg, or WebKitGTK needs to be installed on your host.

## Prerequisites

- **Linux** with [Docker Engine](https://docs.docker.com/engine/install/) and Docker Compose v2
- **For NVIDIA GPU acceleration:** NVIDIA driver + [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html) configured with Docker

## Quick Start

1. Clone this repository:

   ```bash
   git clone https://github.com/md-ziauddin/stemdeck-docker.git
   cd stemdeck-docker
   ```

2. Create your `.env` file (adjust `PUID`/`PGID` if `id -u` / `id -g` differ from `1000`):

   ```bash
   cp .env.example .env
   ```

3. Start StemDeck:

   **With NVIDIA GPU (default):**

   ```bash
   docker compose up -d
   ```

   **CPU-only (no NVIDIA GPU / toolkit):**

   ```bash
   docker compose -f docker-compose.yml -f docker-compose.cpu.yml up -d
   ```

4. Open **http://localhost:8743** in your browser.

## Terminal Command (`install.sh`)

To start and stop the container from any directory without remembering the project path, run:

```bash
./install.sh
```

For CPU-only hosts:

```bash
./install.sh --cpu
```

This creates `.env` (if missing, with your `PUID`/`PGID`), ensures `./jobs` and `./cache` exist, and installs a small `stemdeck` wrapper into `~/.local/bin/stemdeck` (override with `--bin-dir DIR`). No `sudo` is required.

```bash
stemdeck start     # Start container in background and wait until healthy
stemdeck stop      # Stop container (keeps container and data)
stemdeck restart   # Restart container
stemdeck status    # Show container status, health, and URL
stemdeck logs      # Follow logs (accepts extra docker compose logs flags)
stemdeck update    # Pull latest image and recreate container
stemdeck down      # Stop and remove container and network (keeps data)
stemdeck open      # Open http://localhost:<port> in your browser
stemdeck url       # Print the local URL
```

To remove the CLI wrapper later (without touching Docker data or `.env`):

```bash
./install.sh --uninstall
```

## Why `network_mode: host` + `127.0.0.1`?

StemDeck's server mode enforces a **secure-origin check** because browser pitch-shifting requires a secure context (`https://` or `localhost`). Under Docker bridge networking, requests from the host arrive from the bridge gateway IP (e.g., `172.18.0.1`) instead of `127.0.0.1`, which triggers an HTTP 403 asking for HTTPS.

Running with `network_mode: host` and binding uvicorn to `127.0.0.1:${STEMDECK_PORT}`:

- Keeps the client address as `127.0.0.1` so `http://localhost:8743` works out of the box with no TLS warnings.
- Prevents exposing StemDeck's unauthenticated API on your LAN.

> **macOS / Windows / remote LAN access:** `network_mode: host` is Linux-specific. For remote access or Docker Desktop, use bridge networking (`ports: ["8743:8000"]`) behind a TLS-terminating reverse proxy (e.g., Caddy, Traefik, Nginx Proxy Manager, or `tailscale serve`) forwarding `X-Forwarded-Proto: https`.

## Persistent Data Layout

All mutable data lives in gitignored directories next to `docker-compose.yml`, owned by `PUID:PGID`:

| Host Path | Container Path | Contents |
| --- | --- | --- |
| `./jobs` | `/app/jobs` | Separated stems, library registry, uploaded audio, exports |
| `./cache/models` | `/cache/models` | Separation models (e.g., Mel-Band RoFormer) |
| `./cache/torch` | `/cache/torch` | PyTorch / Demucs / beat-tracking checkpoints (`TORCH_HOME`) |
| `./cache/app` | `/cache/app` | Runtime mixdown/export cache |
| `./cache/data` | `/cache/data` | `settings.json`, logs (`./cache/data/logs`), downloads |

## Verification

Check container health, GPU access, and API status:

```bash
docker compose ps
docker exec stemdeck python -c "import torch; print(torch.__version__, 'cuda:', torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'none')"
curl -s http://localhost:8743/api/health
```

## Updating

```bash
docker compose pull
docker compose up -d
```

To pin a specific release, set `STEMDECK_VERSION` in `.env` (for example, `STEMDECK_VERSION=0.23.2`).

## AMD GPU (ROCm)

For Linux hosts with a supported AMD GPU, replace the image tag with `ghcr.io/stemdeckapp/stemdeck:rocm`, remove the `deploy.resources.reservations.devices` block, and pass `/dev/kfd` and `/dev/dri` under `devices:`.

## Uninstall / Cleanup

Stop and remove the container:

```bash
docker compose down
```

To also remove the downloaded image and all local data/models:

```bash
docker rmi ghcr.io/stemdeckapp/stemdeck:latest
rm -rf jobs cache .env
```

## License

This repository contains Docker Compose configuration and documentation only. StemDeck itself is licensed by its authors at [stemdeckapp/stemdeck](https://github.com/stemdeckapp/stemdeck).
