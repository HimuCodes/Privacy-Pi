#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Backup Utility
# Creates a snapshot of all configuration and vital data
# ──────────────────────────────────────────────────────────────
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/opt/privacy-pi}"
BACKUP_DIR="${BACKUP_DIR:-$INSTALL_DIR/backups}"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_FILE="$BACKUP_DIR/privacy-pi-backup-$TIMESTAMP.tar.gz"

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

mkdir -p "$BACKUP_DIR"

info "Starting Privacy Pi backup..."

# Ensure we have permissions
if [[ $EUID -ne 0 ]]; then
   err "This script must be run as root."
   exit 1
fi

cd "$INSTALL_DIR"

# 1. Back up Pi-hole Gravity DB to host directory temporarily
info "Exporting Pi-hole databases..."
docker cp privacy-pi-pihole:/etc/pihole/gravity.db /tmp/gravity.db.bak 2>/dev/null || true
docker cp privacy-pi-pihole:/etc/pihole/pihole-FTL.db /tmp/pihole-FTL.db.bak 2>/dev/null || true

# 2. Build the tarball
info "Creating archive: $BACKUP_FILE"
tar -czf "$BACKUP_FILE" \
    --exclude="backups/*" \
    docker-compose.yml \
    setup.sh \
    .env \
    configs/ \
    scripts/ \
    api/ \
    /tmp/gravity.db.bak \
    /tmp/pihole-FTL.db.bak 2>/dev/null || true

rm -f /tmp/gravity.db.bak /tmp/pihole-FTL.db.bak

# 3. Add WireGuard Docker volume (keys) to tarball
# We find the mountpoint of the wireguard_data volume
WG_VOL=$(docker volume inspect privacy-pi_wireguard_data --format '{{.Mountpoint}}' 2>/dev/null || echo "")

if [[ -n "$WG_VOL" && -d "$WG_VOL" ]]; then
    info "Including WireGuard keys..."
    tar -rf "${BACKUP_FILE%.gz}" -C "/" "${WG_VOL#/}" 2>/dev/null || true
    gzip -f "${BACKUP_FILE%.gz}"
fi

ok "Backup completed: $BACKUP_FILE"
ls -lh "$BACKUP_FILE"
