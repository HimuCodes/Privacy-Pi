#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Set Pi-hole admin password
# Usage: ./set-pihole-password.sh [password]
# If no password provided, reads from .env or prompts interactively
# ──────────────────────────────────────────────────────────────
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
NC='\033[0m'

info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

# Find install directory
if [[ -f "/opt/privacy-pi/backend/.env" ]]; then
    INSTALL_DIR="/opt/privacy-pi/backend"
elif [[ -f "/opt/privacy-pi/.env" ]]; then
    INSTALL_DIR="/opt/privacy-pi"
elif [[ -f "$(dirname "$0")/../.env" ]]; then
    INSTALL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
else
    err "Cannot find Privacy-Pi installation"
fi

# Get password
if [[ $# -ge 1 ]]; then
    PASSWORD="$1"
elif [[ -f "$INSTALL_DIR/.env" ]]; then
    PASSWORD=$(grep "PIHOLE_PASSWORD=" "$INSTALL_DIR/.env" 2>/dev/null | cut -d= -f2)
    if [[ -z "$PASSWORD" || "$PASSWORD" == "changeme" ]]; then
        read -sp "Enter new Pi-hole password: " PASSWORD
        echo
    fi
else
    read -sp "Enter new Pi-hole password: " PASSWORD
    echo
fi

if [[ -z "$PASSWORD" ]]; then
    err "Password cannot be empty"
fi

# Check if Pi-hole container is running
if ! docker ps --format '{{.Names}}' | grep -q "privacy-pi-pihole"; then
    err "Pi-hole container is not running"
fi

# Set the password
info "Setting Pi-hole password..."
docker exec privacy-pi-pihole pihole setpassword "$PASSWORD"

# Update .env file if it exists
if [[ -f "$INSTALL_DIR/.env" ]]; then
    if grep -q "^PIHOLE_PASSWORD=" "$INSTALL_DIR/.env"; then
        sed -i "s/^PIHOLE_PASSWORD=.*/PIHOLE_PASSWORD=$PASSWORD/" "$INSTALL_DIR/.env"
    else
        echo "PIHOLE_PASSWORD=$PASSWORD" >> "$INSTALL_DIR/.env"
    fi
    ok "Password updated in .env"
fi

ok "Pi-hole password set successfully"
echo ""
echo "You can now log in at: http://$(hostname -I | awk '{print $1}'):8080/admin"
