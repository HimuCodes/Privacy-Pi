#!/bin/bash
# ═══════════════════════════════════════════════════════════════════════════
#  Privacy-Pi Uninstaller - Complete removal without reflashing SD card
# ═══════════════════════════════════════════════════════════════════════════
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info() { echo -e "${GREEN}[INFO]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo "  PRIVACY-PI UNINSTALLER"
echo "═══════════════════════════════════════════════════════════════"
echo ""
echo "This will remove:"
echo "  • All Privacy-Pi Docker containers and images"
echo "  • Docker volumes and networks"
echo "  • /opt/privacy-pi directory"
echo "  • Helper commands (privacy-pi, privacy-pi-test, etc.)"
echo "  • Systemd service"
echo "  • Firewall rules"
echo "  • WireGuard configuration and keys"
echo "  • Tailscale (if installed)"
echo ""
read -p "Are you sure? (yes/no): " CONFIRM
if [[ "$CONFIRM" != "yes" ]]; then
    echo "Aborted."
    exit 0
fi

echo ""

# Stop and remove containers
info "Stopping containers..."
for DIR in /opt/privacy-pi/backend /opt/privacy-pi /root/Privacy-Pi/backend; do
    if [[ -f "$DIR/docker-compose.yml" ]]; then
        cd "$DIR"
        docker compose -p privacy-pi down --remove-orphans 2>/dev/null || true
        break
    fi
done

# Remove all privacy-pi containers (in case compose didn't catch them)
info "Removing any remaining containers..."
docker ps -a --format '{{.Names}}' | grep "privacy-pi" | xargs -r docker rm -f 2>/dev/null || true

# Remove Docker images
info "Removing Docker images..."
docker images --format '{{.Repository}}:{{.Tag}}' | grep -E "privacy-pi|pihole|mvance/unbound|linuxserver/wireguard|cloudflare/cloudflared|dperson/torproxy|privoxy" | xargs -r docker rmi -f 2>/dev/null || true

# Remove WireGuard config directory
info "Removing WireGuard configuration..."
rm -rf /opt/privacy-pi/backend/wireguard 2>/dev/null || true
rm -rf /opt/privacy-pi/wireguard 2>/dev/null || true

# Remove Docker volumes
info "Removing Docker volumes..."
docker volume ls --format '{{.Name}}' | grep "privacy-pi" | xargs -r docker volume rm -f 2>/dev/null || true

# Remove Docker network
info "Removing Docker network..."
docker network rm privacy-pi-net 2>/dev/null || true

# Remove installation directories
info "Removing installation directories..."
rm -rf /opt/privacy-pi 2>/dev/null || true

# Remove helper commands
info "Removing helper commands..."
rm -f /usr/local/bin/privacy-pi \
      /usr/local/bin/privacy-pi-test \
      /usr/local/bin/privacy-pi-status \
      /usr/local/bin/privacy-pi-restart \
      /usr/local/bin/privacy-pi-logs \
      /usr/local/bin/privacy-pi-password \
      /usr/local/bin/privacy-pi-update 2>/dev/null || true

# Remove systemd service
info "Removing systemd service..."
systemctl stop privacy-pi.service 2>/dev/null || true
systemctl disable privacy-pi.service 2>/dev/null || true
rm -f /etc/systemd/system/privacy-pi.service 2>/dev/null || true
systemctl daemon-reload

# Remove sysctl config
info "Removing sysctl config..."
rm -f /etc/sysctl.d/99-privacy-pi.conf 2>/dev/null || true

# Clean up iptables rules (hairpin NAT)
info "Cleaning firewall rules..."
iptables -t nat -F POSTROUTING 2>/dev/null || true
if command -v nft &>/dev/null; then
    nft flush chain ip raw PREROUTING 2>/dev/null || true
fi

# Re-enable systemd-resolved if it was disabled
info "Re-enabling systemd-resolved..."
if [[ -f /lib/systemd/system/systemd-resolved.service ]]; then
    systemctl enable systemd-resolved 2>/dev/null || true
    systemctl start systemd-resolved 2>/dev/null || true
    ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf 2>/dev/null || true
fi

# Prune Docker to free space
info "Pruning unused Docker data..."
docker system prune -f 2>/dev/null || true

# Remove Tailscale if installed
if command -v tailscale &>/dev/null; then
    info "Removing Tailscale..."
    tailscale logout 2>/dev/null || true
    systemctl stop tailscaled 2>/dev/null || true
    systemctl disable tailscaled 2>/dev/null || true
    
    # Remove Tailscale package based on distro
    if command -v apt-get &>/dev/null; then
        apt-get remove --purge -y tailscale 2>/dev/null || true
    elif command -v dnf &>/dev/null; then
        dnf remove -y tailscale 2>/dev/null || true
    elif command -v pacman &>/dev/null; then
        pacman -Rs --noconfirm tailscale 2>/dev/null || true
    fi
    
    rm -rf /var/lib/tailscale 2>/dev/null || true
fi

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo -e "  ${GREEN}UNINSTALL COMPLETE${NC}"
echo "═══════════════════════════════════════════════════════════════"
echo ""
echo "Privacy-Pi has been removed. Your Pi is back to a clean state."
echo ""
echo "To reinstall, run:"
echo "  cd /root/Privacy-Pi && sudo ./install.sh"
echo ""
echo "Note: Docker itself was NOT removed. To remove Docker:"
echo "  apt remove --purge docker-ce docker-ce-cli containerd.io"
echo ""
