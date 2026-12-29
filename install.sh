#!/usr/bin/env bash
set -euo pipefail

# Installs a `stemdeck` CLI wrapper (default: ~/.local/bin/stemdeck) so you
# can start, stop, inspect, and update this Docker Compose stack from anywhere.
#
# Usage:
#   ./install.sh                  Install the `stemdeck` command (NVIDIA GPU mode)
#   ./install.sh --cpu            Configure .env for CPU-only mode and install
#   ./install.sh --bin-dir DIR    Install the wrapper to a custom directory
#   ./install.sh --uninstall      Remove the installed `stemdeck` wrapper
#   ./install.sh --help           Show this help text

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${HOME}/.local/bin"
MODE="install"
CPU_MODE=0

usage() {
    sed -n '3,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

die() {
    echo "Error: $*" >&2
    exit 1
}

set_env_var() {
    local file="$1" key="$2" val="$3"
    if grep -qE "^${key}=" "$file"; then
        sed -i "s|^${key}=.*|${key}=${val}|" "$file"
    else
        printf '\n%s=%s\n' "$key" "$val" >> "$file"
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --cpu)       CPU_MODE=1 ;;
        --bin-dir)   shift; [[ $# -gt 0 ]] || die "--bin-dir requires a directory."; BIN_DIR="$1" ;;
        --uninstall) MODE="uninstall" ;;
        --help|-h)   usage; exit 0 ;;
        *)           die "Unknown option: $1 (try --help)" ;;
    esac
    shift
done

TARGET="${BIN_DIR}/stemdeck"

if [[ "$MODE" == "uninstall" ]]; then
    if [[ -e "$TARGET" || -L "$TARGET" ]]; then
        rm -f "$TARGET"
        echo "Removed ${TARGET}"
    else
        echo "Nothing to remove at ${TARGET}"
    fi
    echo "Note: Docker container, image, ./jobs, ./cache, and .env were not touched."
    exit 0
fi

command -v docker >/dev/null 2>&1 || die "docker is not installed or not on PATH."
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 ('docker compose') is required."

if [[ ! -f "${PROJECT_DIR}/docker-compose.yml" ]]; then
    die "docker-compose.yml not found in ${PROJECT_DIR}"
fi

# Ensure runtime directories exist with current user ownership.
mkdir -p "${PROJECT_DIR}/jobs" "${PROJECT_DIR}/cache/models" "${PROJECT_DIR}/cache/torch" "${PROJECT_DIR}/cache/app" "${PROJECT_DIR}/cache/data"

# Initialize .env from .env.example if missing.
ENV_FILE="${PROJECT_DIR}/.env"
if [[ ! -f "$ENV_FILE" ]]; then
    cp "${PROJECT_DIR}/.env.example" "$ENV_FILE"
    set_env_var "$ENV_FILE" "PUID" "$(id -u)"
    set_env_var "$ENV_FILE" "PGID" "$(id -g)"
    echo "Created ${ENV_FILE} (PUID=$(id -u), PGID=$(id -g))"
else
    echo "Keeping existing ${ENV_FILE}"
fi

if [[ "$CPU_MODE" -eq 1 ]]; then
    set_env_var "$ENV_FILE" "COMPOSE_FILE" "docker-compose.yml:docker-compose.cpu.yml"
    set_env_var "$ENV_FILE" "STEMDECK_DEMUCS_DEVICE" "cpu"
    echo "Configured CPU-only mode in ${ENV_FILE}"
elif ! command -v nvidia-smi >/dev/null 2>&1; then
    echo "Warning: nvidia-smi not found. If this host has no NVIDIA GPU, re-run with ./install.sh --cpu" >&2
fi

mkdir -p "$BIN_DIR"
PROJECT_DIR_QUOTED="$(printf '%q' "$PROJECT_DIR")"

cat <<WRAPPER_HEADER_EOF > "$TARGET"
#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR=${PROJECT_DIR_QUOTED}
WRAPPER_HEADER_EOF

cat <<'WRAPPER_EOF' >> "$TARGET"
read_env() {
    local key="$1" default="$2" val=""
    if [[ -f "${PROJECT_DIR}/.env" ]]; then
        val="$(grep -E "^${key}=" "${PROJECT_DIR}/.env" | tail -n1 | cut -d= -f2- | tr -d "\"' \r" || true)"
    fi
    printf '%s' "${val:-$default}"
}

compose() {
    docker compose --project-directory "$PROJECT_DIR" "$@"
}

PORT="$(read_env STEMDECK_PORT 8000)"
URL="http://localhost:${PORT}"

usage() {
    cat <<USAGE
Usage: stemdeck <command>

Manage the StemDeck Docker stack (${PROJECT_DIR}).

Commands:
  start     Start StemDeck in the background and wait until healthy
  stop      Stop the running container (keeps container and data)
  restart   Restart the container
  down      Stop and remove the container and network (keeps data)
  status    Show container status, health, and URL
  logs      Follow container logs (accepts extra docker compose logs flags)
  update    Pull the latest image and recreate the container
  open      Open ${URL} in the default browser
  url       Print ${URL}
  help      Show this help text
USAGE
}

wait_healthy() {
    local cid="" health=""
    cid="$(compose ps -q stemdeck 2>/dev/null || true)"
    if [[ -z "$cid" ]]; then
        return 0
    fi
    for _ in $(seq 1 20); do
        health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$cid" 2>/dev/null || true)"
        case "$health" in
            healthy)
                echo "StemDeck is healthy at ${URL}"
                return 0
                ;;
            unhealthy|exited|dead)
                echo "StemDeck state: ${health} (check: stemdeck logs --tail 50)" >&2
                return 1
                ;;
        esac
        sleep 2
    done
    echo "StemDeck started (still initializing). Check status with: stemdeck status"
}

cmd="${1:-help}"
if [[ $# -gt 0 ]]; then
    shift
fi

case "$cmd" in
    start)
        compose up -d "$@"
        wait_healthy
        ;;
    stop)
        compose stop "$@"
        ;;
    restart)
        compose restart "$@"
        wait_healthy
        ;;
    down)
        compose down "$@"
        ;;
    status)
        compose ps
        cid="$(compose ps -q stemdeck 2>/dev/null || true)"
        if [[ -n "$cid" ]]; then
            health="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$cid" 2>/dev/null || echo unknown)"
            echo "Health : ${health}"
            echo "URL    : ${URL}"
        else
            echo "StemDeck is not running. Start it with: stemdeck start"
        fi
        ;;
    logs)
        compose logs -f "$@"
        ;;
    update)
        compose pull
        compose up -d
        wait_healthy
        ;;
    open)
        if command -v xdg-open >/dev/null 2>&1; then
            xdg-open "$URL" >/dev/null 2>&1 &
        elif command -v open >/dev/null 2>&1; then
            open "$URL"
        else
            echo "$URL"
        fi
        ;;
    url)
        echo "$URL"
        ;;
    help|-h|--help)
        usage
        ;;
    *)
        echo "Unknown command: ${cmd}" >&2
        usage >&2
        exit 1
        ;;
esac
WRAPPER_EOF

chmod +x "$TARGET"
echo "Installed CLI wrapper to ${TARGET}"

case ":${PATH}:" in
    *":${BIN_DIR}:"*) ;;
    *)
        echo
        echo "Note: ${BIN_DIR} is not currently on your PATH."
        echo "Add this line to your shell profile (~/.bashrc or ~/.zshrc):"
        echo "  export PATH=\"${BIN_DIR}:\$PATH\""
        ;;
esac

cat <<DONE

Commands available from any terminal:
  stemdeck start     Start the container
  stemdeck stop      Stop the container
  stemdeck restart   Restart the container
  stemdeck status    Check status and health
  stemdeck logs      Follow logs
  stemdeck update    Pull latest image and restart
  stemdeck down      Stop and remove container
  stemdeck open      Open web UI in browser

To remove the CLI wrapper later:
  ${PROJECT_DIR}/install.sh --uninstall
DONE
