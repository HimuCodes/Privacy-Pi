#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Restore Utility
# Restores a Privacy Pi backup archive
# ──────────────────────────────────────────────────────────────
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/opt/privacy-pi}"

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

if [[ $EUID -ne 0 ]]; then
   err "This script must be run as root."
   exit 1
fi

if [[ -z "${1:-}" || ! -f "$1" ]]; then
    err "Usage: $0 <path-to-backup.tar.gz>"
    exit 1
fi

BACKUP_FILE=$(realpath "$1")

info "Restoring Privacy Pi from: $BACKUP_FILE"

# 1. Stop containers
info "Stopping services..."
cd "$INSTALL_DIR"
docker compose down || true

# 2. Extract files
info "Extracting files to $INSTALL_DIR..."
tar -xzf "$BACKUP_FILE" -C "$INSTALL_DIR"

# 3. Restore WireGuard volume if it exists in the archive
WG_VOL=$(docker volume inspect privacy-pi_wireguard_data --format '{{.Mountpoint}}' 2>/dev/null || echo "")
if [[ -n "$WG_VOL" ]]; then
    info "Restoring WireGuard keys..."
    # The tarball might have var/lib/docker/volumes/... inside it
    tar -xzf "$BACKUP_FILE" -C "/" "${WG_VOL#/}" 2>/dev/null || true
fi

# 4. Restart containers
info "Starting services..."
docker compose up -d

# 5. Restore Pi-hole databases
info "Restoring Pi-hole databases..."
sleep 5 # Wait for pihole to start
if [[ -f "$INSTALL_DIR/tmp/gravity.db.bak" ]]; then
    docker cp "$INSTALL_DIR/tmp/gravity.db.bak" privacy-pi-pihole:/etc/pihole/gravity.db 2>/dev/null || true
    docker exec privacy-pi-pihole pihole restartdns reload-lists
    rm -f "$INSTALL_DIR/tmp/gravity.db.bak"
fi

if [[ -f "$INSTALL_DIR/tmp/pihole-FTL.db.bak" ]]; then
    docker cp "$INSTALL_DIR/tmp/pihole-FTL.db.bak" privacy-pi-pihole:/etc/pihole/pihole-FTL.db 2>/dev/null || true
    rm -f "$INSTALL_DIR/tmp/pihole-FTL.db.bak"
fi

ok "Restore completed successfully!"
$INSTALL_DIR/scripts/healthcheck.sh || true
