#!/usr/bin/env bash
set -euo pipefail

# Traintrain backend deployment script
# Usage: ./scripts/deploy.sh [--first-run]

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BACKEND_DIR="$(dirname "$SCRIPT_DIR")"
cd "$BACKEND_DIR"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

# Check prerequisites
command -v docker >/dev/null 2>&1 || error "Docker not found"
command -v docker compose >/dev/null 2>&1 || error "Docker Compose not found"

# Check .env exists
if [ ! -f .env ]; then
    error ".env file not found. Copy .env.example and fill in the values:\n  cp .env.example .env && nano .env"
fi

# Validate required env vars
source .env
[ -z "${PRIM_API_KEY:-}" ] && error "PRIM_API_KEY not set in .env"
[ -z "${DB_PASSWORD:-}" ] && error "DB_PASSWORD not set in .env"
[ -z "${JWT_SECRET:-}" ] && error "JWT_SECRET not set in .env"

# Warn if secrets look like defaults
if [ "${JWT_SECRET:-}" = "dev-secret-change-me" ]; then
    warn "JWT_SECRET is still the default value — change it for production!"
fi

info "Building and starting services..."
docker compose up -d --build

info "Waiting for services to be healthy..."
sleep 5

# Check health
for i in 1 2 3 4 5; do
    if docker compose exec -T api python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')" 2>/dev/null; then
        info "API is healthy"
        break
    fi
    if [ "$i" = "5" ]; then
        error "API health check failed after 5 attempts"
    fi
    sleep 3
done

# First run: create tables and run initial GTFS import
if [ "${1:-}" = "--first-run" ]; then
    info "First run: importing GTFS data (this may take ~5 minutes)..."
    docker compose exec -T api python scripts/import_gtfs.py
    info "GTFS import complete"
fi

# Show status
info "Deployment complete. Services:"
docker compose ps

info "Smoke test:"
curl -sf https://traintrain.chenu.ch/health 2>/dev/null && info "HTTPS health check OK" || warn "HTTPS not reachable yet (DNS/cert may still be propagating)"
