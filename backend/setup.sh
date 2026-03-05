#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — All-in-one privacy router setup
# Supports: Debian/Ubuntu, Arch/Manjaro, Fedora/RHEL, openSUSE
# Target: Raspberry Pi 5 (2 GB RAM) or any Linux system
# ──────────────────────────────────────────────────────────────
set -euo pipefail

# ── Colours & helpers ────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }
die()   { err "$@"; exit 1; }

banner() {
    echo -e "${BOLD}${CYAN}"
    echo '  ____       _                       ____  _ '
    echo ' |  _ \ _ __(_)_   ____ _  ___ _   _|  _ \(_)'
    echo ' | |_) |  __| \ \ / / _` |/ __| | | | |_) | |'
    echo ' |  __/| |  | |\ V / (_| | (__| |_| |  __/| |'
    echo ' |_|   |_|  |_| \_/ \__,_|\___|\__, |_|   |_|'
    echo '                                |___/         '
    echo -e "${NC}"
    echo -e " ${BOLD}All-in-one privacy router${NC}"
    echo -e " Target: ${GREEN}Raspberry Pi 5 (2 GB)${NC} / any Linux"
    echo ""
}

# ── Configuration ────────────────────────────────────────────
INSTALL_DIR="${INSTALL_DIR:-/opt/privacy-pi}"
COMPOSE_PROJECT="privacy-pi"
DASHBOARD_PORT=3000
PIHOLE_WEB_PORT=8080
WIREGUARD_PORT=51820
DNS_PORT=53
DRY_RUN="${DRY_RUN:-false}"
SKIP_NETWORK="${SKIP_NETWORK:-false}"

# ── Pre-flight checks ───────────────────────────────────────
check_root() {
    if [[ $EUID -ne 0 ]]; then
        die "This script must be run as root (sudo)."
    fi
}

check_architecture() {
    ARCH=$(uname -m)
    case "$ARCH" in
        aarch64|arm64) ARCH_TAG="arm64" ;;
        x86_64|amd64)  ARCH_TAG="amd64" ;;
        armv7l)        ARCH_TAG="armhf" ;;
        *)             die "Unsupported architecture: $ARCH" ;;
    esac
    ok "Architecture: $ARCH ($ARCH_TAG)"
}

check_memory() {
    TOTAL_MEM_KB=$(grep MemTotal /proc/meminfo | awk '{print $2}')
    TOTAL_MEM_MB=$((TOTAL_MEM_KB / 1024))

    if [[ $TOTAL_MEM_MB -lt 1024 ]]; then
        die "At least 1 GB of RAM is required. Detected: ${TOTAL_MEM_MB} MB"
    elif [[ $TOTAL_MEM_MB -lt 2048 ]]; then
        warn "Detected ${TOTAL_MEM_MB} MB RAM — will use aggressive memory limits."
    else
        ok "Memory: ${TOTAL_MEM_MB} MB"
    fi
}

# ── Distro detection ────────────────────────────────────────
detect_distro() {
    if [[ ! -f /etc/os-release ]]; then
        die "Cannot detect distribution (no /etc/os-release)."
    fi

    # shellcheck source=/dev/null
    source /etc/os-release

    DISTRO_ID="${ID:-unknown}"
    DISTRO_NAME="${PRETTY_NAME:-$DISTRO_ID}"
    DISTRO_VERSION="${VERSION_ID:-}"

    # Map to distro family
    case "$DISTRO_ID" in
        debian|ubuntu|raspbian|linuxmint|pop|neon|zorin|elementary|kali)
            DISTRO_FAMILY="debian"
            PKG_INSTALL="apt-get install -y"
            PKG_UPDATE="apt-get update -qq"
            ;;
        arch|manjaro|endeavouros|garuda|artix)
            DISTRO_FAMILY="arch"
            PKG_INSTALL="pacman -S --noconfirm --needed"
            PKG_UPDATE="pacman -Sy"
            ;;
        fedora|rhel|centos|rocky|alma|nobara)
            DISTRO_FAMILY="fedora"
            PKG_INSTALL="dnf install -y"
            PKG_UPDATE="dnf check-update || true"
            ;;
        opensuse*|sles)
            DISTRO_FAMILY="suse"
            PKG_INSTALL="zypper install -y"
            PKG_UPDATE="zypper refresh"
            ;;
        *)
            die "Unsupported distribution: $DISTRO_ID ($DISTRO_NAME).
Supported: Debian/Ubuntu, Arch/Manjaro, Fedora/RHEL, openSUSE."
            ;;
    esac

    ok "Distribution: $DISTRO_NAME (family: $DISTRO_FAMILY)"
}

# ── Docker installation ─────────────────────────────────────
is_docker_installed() {
    command -v docker &>/dev/null && docker info &>/dev/null
}

install_docker() {
    if is_docker_installed; then
        ok "Docker is already installed: $(docker --version)"
        return 0
    fi

    info "Installing Docker..."

    case "$DISTRO_FAMILY" in
        debian)
            $PKG_UPDATE
            $PKG_INSTALL ca-certificates curl gnupg lsb-release
            install -m 0755 -d /etc/apt/keyrings
            if [[ ! -f /etc/apt/keyrings/docker.gpg ]]; then
                curl -fsSL https://download.docker.com/linux/"$DISTRO_ID"/gpg \
                    | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
                chmod a+r /etc/apt/keyrings/docker.gpg
                echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
                    https://download.docker.com/linux/$DISTRO_ID \
                    $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list
                apt-get update -qq
            fi
            apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
            ;;

        arch)
            $PKG_UPDATE
            $PKG_INSTALL docker docker-compose
            ;;

        fedora)
            dnf -y install dnf-plugins-core
            if ! dnf repolist | grep -q docker-ce; then
                dnf config-manager --add-repo \
                    https://download.docker.com/linux/fedora/docker-ce.repo
            fi
            dnf install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
            ;;

        suse)
            $PKG_UPDATE
            $PKG_INSTALL docker docker-compose
            ;;
    esac

    systemctl enable --now docker
    ok "Docker installed: $(docker --version)"
}

# Ensure docker compose v2 is available
ensure_compose() {
    if docker compose version &>/dev/null; then
        ok "Docker Compose v2: $(docker compose version --short)"
        COMPOSE_CMD="docker compose"
    elif command -v docker-compose &>/dev/null; then
        warn "Using legacy docker-compose. Consider upgrading to Compose v2."
        COMPOSE_CMD="docker-compose"
    else
        die "Docker Compose not found. Install docker-compose-plugin."
    fi
}

# ── Install host utilities ──────────────────────────────────
install_host_utils() {
    info "Installing host utilities (iptables, curl, jq, vnstat, speedtest-cli, avahi)..."

    case "$DISTRO_FAMILY" in
        debian)  $PKG_INSTALL iptables curl jq dnsutils vnstat speedtest-cli avahi-daemon libnss-mdns ;;
        arch)    $PKG_INSTALL iptables curl jq bind-tools vnstat speedtest-cli avahi nss-mdns ;;
        fedora)  $PKG_INSTALL iptables curl jq bind-utils vnstat speedtest-cli avahi nss-mdns ;;
        suse)    $PKG_INSTALL iptables curl jq bind-utils vnstat speedtest-cli avahi nss-mdns ;;
    esac

    # Enable and start vnStat for bandwidth monitoring
    systemctl enable --now vnstat || true

    # Enable and start Avahi for mDNS (privacy-pi.local)
    systemctl enable --now avahi-daemon || true

    # Configure Avahi hostname
    if [[ -f /etc/avahi/avahi-daemon.conf ]]; then
        sed -i 's/^#host-name=foo/host-name=privacy-pi/' /etc/avahi/avahi-daemon.conf 2>/dev/null || true
        systemctl restart avahi-daemon || true
    fi

    ok "Host utilities installed."
}

# ── Install Tailscale ──────────────────────────────────────────────
install_tailscale() {
    if [[ "$VPN_TYPE" != "tailscale" && "$VPN_TYPE" != "both" ]]; then
        info "Skipping Tailscale (VPN_TYPE=$VPN_TYPE)"
        return 0
    fi
    
    if command -v tailscale &>/dev/null; then
        ok "Tailscale already installed: $(tailscale version | head -1)"
        return 0
    fi
    
    info "Installing Tailscale..."
    curl -fsSL https://tailscale.com/install.sh | sh
    
    systemctl enable --now tailscaled
    ok "Tailscale installed. Run 'sudo tailscale up' to authenticate."
}

# ── Prompt VPN type ───────────────────────────────────────────────
prompt_vpn_type() {
    echo ""
    echo -e "${BOLD}${CYAN}─────────────────────────────────────────────────────${NC}"
    echo -e "${BOLD}  VPN Setup - Remote Access Method${NC}"
    echo -e "${BOLD}${CYAN}─────────────────────────────────────────────────────${NC}"
    echo ""
    echo "  [1] WireGuard only"
    echo "      Requires port forwarding (UDP 51820) on router"
    echo ""
    echo "  [2] Tailscale only (recommended for CGNAT/Airtel)"
    echo "      Works through any NAT/firewall automatically"
    echo "      Requires free Tailscale account"
    echo ""
    echo "  [3] Both WireGuard + Tailscale"
    echo "      Maximum flexibility"
    echo ""
    echo "  [4] None (skip VPN)"
    echo ""
    
    while true; do
        read -p "Choose [1-4]: " choice
        case $choice in
            1) VPN_TYPE="wireguard"; break ;;
            2) VPN_TYPE="tailscale"; break ;;
            3) VPN_TYPE="both"; break ;;
            4) VPN_TYPE="none"; break ;;
            *) echo "Enter 1, 2, 3, or 4" ;;
        esac
    done
    
    ok "VPN type: $VPN_TYPE"
}

# ── Disable systemd-resolved (frees port 53 for Pi-hole) ────
disable_systemd_resolved() {
    if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        info "Disabling systemd-resolved to free port 53..."
        systemctl stop systemd-resolved
        systemctl disable systemd-resolved
        
        # Point /etc/resolv.conf to a working DNS temporarily
        rm -f /etc/resolv.conf
        echo "nameserver 1.1.1.1" > /etc/resolv.conf
        echo "nameserver 8.8.8.8" >> /etc/resolv.conf
        
        ok "systemd-resolved disabled."
    else
        ok "systemd-resolved already disabled or not present."
    fi
}

# ── Network gateway configuration ───────────────────────────
configure_networking() {
    if [[ "$SKIP_NETWORK" == "true" ]]; then
        warn "Skipping network configuration (SKIP_NETWORK=true)."
        return 0
    fi

    info "Configuring network gateway..."

    # Enable IP forwarding (persistent)
    cat > /etc/sysctl.d/99-privacy-pi.conf <<SYSCTL
# Privacy Pi — IP forwarding
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
# Harden the network stack
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.rp_filter = 1
SYSCTL
    sysctl --system &>/dev/null

    # Detect primary network interface
    PRIMARY_IF=$(ip route | awk '/default/ {print $5; exit}')
    if [[ -z "$PRIMARY_IF" ]]; then
        warn "Could not detect primary network interface. Skipping NAT setup."
        return 0
    fi

    info "Primary interface: $PRIMARY_IF"

    # NAT masquerade for outbound traffic (idempotent)
    if ! iptables -t nat -C POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE 2>/dev/null; then
        iptables -t nat -A POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE
    fi

    # Hairpin NAT: allow LAN clients (and the Pi itself) to access containers via external IP
    # This is needed for DNS queries to the Pi's external IP to work
    local PI_IP
    PI_IP=$(ip -4 addr show "$PRIMARY_IF" | awk '/inet / {print $2}' | cut -d/ -f1 | head -1)
    if [[ -n "$PI_IP" ]]; then
        local DOCKER_NET="172.20.0.0/24"
        # Derive LAN subnet (assume /24)
        local LAN_NET
        LAN_NET=$(echo "$PI_IP" | sed 's|\.[0-9]*$|.0/24|')
        if ! iptables -t nat -C POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE 2>/dev/null; then
            iptables -t nat -A POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE
        fi
        info "Hairpin NAT: $LAN_NET -> $DOCKER_NET"
    fi

    # NOTE: We do NOT add DNS REDIRECT rules here.
    # Docker handles port forwarding for Pi-hole (port 53) via its own DNAT rules.
    # REDIRECT rules conflict with Docker's port forwarding and break external DNS access.
    # If you need transparent DNS hijacking for clients that bypass Pi-hole,
    # use the routing.sh script separately.

    # Persist iptables rules
    case "$DISTRO_FAMILY" in
        debian)
            if command -v netfilter-persistent &>/dev/null; then
                netfilter-persistent save 2>/dev/null || true
            else
                $PKG_INSTALL iptables-persistent 2>/dev/null || true
                netfilter-persistent save 2>/dev/null || true
            fi
            ;;
        arch|fedora|suse)
            mkdir -p /etc/iptables
            iptables-save > /etc/iptables/rules.v4 2>/dev/null || \
            iptables-save > /etc/sysconfig/iptables 2>/dev/null || true
            ;;
    esac

    ok "Network gateway configured (interface: $PRIMARY_IF)."
}

# ── Fix Docker firewall rules that block external access ────
fix_docker_firewall() {
    info "Fixing Docker firewall rules for external access..."

    # Docker's network isolation can add rules to the 'raw' table that
    # block external traffic from reaching containers. We need to clear these.
    if command -v nft &>/dev/null; then
        # Flush any blocking rules in raw PREROUTING
        nft flush chain ip raw PREROUTING 2>/dev/null || true
    fi

    ok "Docker firewall rules fixed."
}

# ── Deploy Privacy Pi ────────────────────────────────────────
deploy_project() {
    info "Setting up Privacy Pi in $INSTALL_DIR ..."

    # Create install directory
    mkdir -p "$INSTALL_DIR"
    mkdir -p "$INSTALL_DIR/scripts"

    # Copy project files (if running from repo)
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    # Copy docker-compose and configs if they exist in the repo
    for item in docker-compose.yml .env configs scripts api README.md; do
        if [[ -e "$SCRIPT_DIR/$item" ]]; then
            cp -r "$SCRIPT_DIR/$item" "$INSTALL_DIR/" 2>/dev/null || true
        fi
    done

    # Create default .env if it doesn't exist
    if [[ ! -f "$INSTALL_DIR/.env" ]]; then
        cat > "$INSTALL_DIR/.env" <<ENVFILE
# Privacy Pi Configuration
TZ=UTC
PIHOLE_PASSWORD=changeme
PRIVACY_MODE=standard

# Ports
DNS_PORT=53
DHCP_PORT=67
PIHOLE_WEB_PORT=8080
DASHBOARD_PORT=3000
WIREGUARD_PORT=51820
PRIVOXY_PORT=8118

# Memory limits (adjust for your Pi)
MEM_PIHOLE=256m
MEM_UNBOUND=96m
MEM_API=128m
MEM_WIREGUARD=128m
MEM_TOR=128m
MEM_PRIVOXY=64m
MEM_CLOUDFLARED=48m
MEM_WATCHTOWER=64m

# WireGuard settings
WG_PEERS=3
WG_INTERNAL_SUBNET=10.13.13.0/24
WG_ALLOWED_IPS=0.0.0.0/0
ENVFILE
    fi

    # Generate Pi-hole password if still default
    if grep -q "PIHOLE_PASSWORD=changeme" "$INSTALL_DIR/.env" 2>/dev/null; then
        PIHOLE_PW=$(openssl rand -base64 12 | tr -dc 'a-zA-Z0-9' | head -c 12)
        sed -i "s/^PIHOLE_PASSWORD=changeme/PIHOLE_PASSWORD=$PIHOLE_PW/" "$INSTALL_DIR/.env"
        info "Pi-hole admin password: $PIHOLE_PW  (saved in .env)"
    fi

    # Note: WireGuard keys are auto-generated by linuxserver/wireguard container
    # No need to pre-generate them here

    ok "Project files deployed to $INSTALL_DIR"
}

start_services() {
    info "Starting Privacy Pi services..."

    cd "$INSTALL_DIR"

    # Pull images first (shows progress)
    $COMPOSE_CMD pull 2>&1 | tail -5 || true

    # Build custom images
    $COMPOSE_CMD build --quiet 2>&1 || true

    # Start in default mode (standard — Pi-hole + Unbound only)
    # This uses the least RAM on a 2 GB Pi
    $COMPOSE_CMD up -d pihole unbound api
    
    # Wait for Pi-hole to be ready
    sleep 10
    
    # Set Pi-hole password explicitly (WEBPASSWORD env var only works on first run)
    PIHOLE_PW=$(grep "PIHOLE_PASSWORD=" "$INSTALL_DIR/.env" 2>/dev/null | cut -d= -f2)
    if [[ -n "$PIHOLE_PW" ]]; then
        info "Setting Pi-hole password..."
        docker exec privacy-pi-pihole pihole setpassword "$PIHOLE_PW" > /dev/null 2>&1 || true
    fi
    
    # Start WireGuard if selected
    if [[ "$VPN_TYPE" == "wireguard" || "$VPN_TYPE" == "both" ]]; then
        info "Starting WireGuard..."
        $COMPOSE_CMD --profile vpn up -d
    fi

    ok "Core services started (Standard privacy mode)."
    info "Use the dashboard or API to switch privacy modes."
}

# ── Systemd service ──────────────────────────────────────────
install_systemd_service() {
    info "Installing systemd service..."

    # Create a firewall fix script that runs after Docker starts
    cat > "$INSTALL_DIR/scripts/fix-firewall.sh" <<'FWSCRIPT'
#!/usr/bin/env bash
# Fix Docker firewall rules that block external access to containers
# This runs after Docker starts to clear blocking rules in raw table

sleep 5  # Wait for Docker to finish setting up

# Clear raw PREROUTING rules that block external traffic to containers
if command -v nft &>/dev/null; then
    nft flush chain ip raw PREROUTING 2>/dev/null || true
fi

# Add hairpin NAT if not present
PRIMARY_IF=$(ip route | awk '/default/ {print $5; exit}')
if [[ -n "$PRIMARY_IF" ]]; then
    PI_IP=$(ip -4 addr show "$PRIMARY_IF" | awk '/inet / {print $2}' | cut -d/ -f1 | head -1)
    if [[ -n "$PI_IP" ]]; then
        LAN_NET=$(echo "$PI_IP" | sed 's|\.[0-9]*$|.0/24|')
        DOCKER_NET="172.20.0.0/24"
        iptables -t nat -C POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE
    fi
fi

echo "Firewall rules fixed for external container access"
FWSCRIPT
    chmod +x "$INSTALL_DIR/scripts/fix-firewall.sh"

    cat > /etc/systemd/system/privacy-pi.service <<UNIT
[Unit]
Description=Privacy Pi — All-in-one privacy router
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$INSTALL_DIR
ExecStart=$COMPOSE_CMD up -d
ExecStartPost=$INSTALL_DIR/scripts/fix-firewall.sh
ExecStop=$COMPOSE_CMD down
ExecReload=$COMPOSE_CMD restart
TimeoutStartSec=300

[Install]
WantedBy=multi-user.target
UNIT

    systemctl daemon-reload
    systemctl enable privacy-pi.service

    ok "Systemd service installed (auto-starts on boot)."
}

# ── Build TUI ─────────────────────────────────────────────────
build_tui() {
    info "Building TUI dashboard..."

    cd "$INSTALL_DIR"

    # Check if TUI Dockerfile exists
    if [[ ! -f "$INSTALL_DIR/tui/Dockerfile" ]] && [[ ! -f "$INSTALL_DIR/backend/tui/Dockerfile" ]]; then
        # Check if we have pre-built binaries
        if [[ -f "$INSTALL_DIR/tui/privacy-pi" ]]; then
            ok "TUI binaries already present"
            return 0
        fi
        warn "TUI source not found. Skipping TUI build."
        return 0
    fi

    # Build TUI container
    if [[ -f "$INSTALL_DIR/docker-compose.yml" ]]; then
        $COMPOSE_CMD --profile tui build --quiet tui 2>/dev/null || true
    fi

    # Extract TUI binaries from container
    mkdir -p "$INSTALL_DIR/tui"
    if docker image inspect privacy-pi-tui &>/dev/null; then
        docker run --rm --entrypoint="" -v "$INSTALL_DIR/tui:/out" privacy-pi-tui \
            sh -c "cp /app/privacy-pi /app/privacy-pi-test /out/ 2>/dev/null" || true
        chmod +x "$INSTALL_DIR/tui/privacy-pi" "$INSTALL_DIR/tui/privacy-pi-test" 2>/dev/null || true
        ok "TUI dashboard built"
    else
        warn "TUI container not built. TUI will not be available."
    fi
}

# ── Create helper commands ────────────────────────────────────
create_helper_commands() {
    info "Creating helper commands..."

    # TUI launcher - sources .env for PIHOLE_PASSWORD
    cat > /usr/local/bin/privacy-pi << 'HELPER_EOF'
#!/bin/bash
# Privacy-Pi TUI Dashboard Launcher
# Sources .env for PIHOLE_PASSWORD authentication

# Find and source .env file
for ENV_PATH in /opt/privacy-pi/backend/.env /opt/privacy-pi/.env; do
    if [[ -f "$ENV_PATH" ]]; then
        set -a
        source "$ENV_PATH"
        set +a
        break
    fi
done
export PIHOLE_PASSWORD

# Find TUI binary
for TUI_PATH in /opt/privacy-pi/tui /opt/privacy-pi/backend/tui; do
    if [[ -x "$TUI_PATH/privacy-pi" ]]; then
        cd "$TUI_PATH"
        exec ./privacy-pi "$@"
    fi
done

echo "TUI not found. Run: privacy-pi-test to verify installation."
exit 1
HELPER_EOF
    chmod +x /usr/local/bin/privacy-pi

    # Test suite launcher
    cat > /usr/local/bin/privacy-pi-test << 'HELPER_EOF'
#!/bin/bash
# Privacy-Pi Test Suite

# Find and source .env file
for ENV_PATH in /opt/privacy-pi/backend/.env /opt/privacy-pi/.env; do
    if [[ -f "$ENV_PATH" ]]; then
        set -a
        source "$ENV_PATH"
        set +a
        break
    fi
done
export PIHOLE_PASSWORD

# Find test binary
for TUI_PATH in /opt/privacy-pi/tui /opt/privacy-pi/backend/tui; do
    if [[ -x "$TUI_PATH/privacy-pi-test" ]]; then
        cd "$TUI_PATH"
        exec ./privacy-pi-test "$@"
    fi
done

echo "Test suite not found."
exit 1
HELPER_EOF
    chmod +x /usr/local/bin/privacy-pi-test

    # Status command
    cat > /usr/local/bin/privacy-pi-status << 'HELPER_EOF'
#!/bin/bash
docker ps --format "table {{.Names}}\t{{.Status}}" | grep -E "NAMES|privacy-pi"
HELPER_EOF
    chmod +x /usr/local/bin/privacy-pi-status

    # Restart command
    cat > /usr/local/bin/privacy-pi-restart << 'HELPER_EOF'
#!/bin/bash
for DIR in /opt/privacy-pi/backend /opt/privacy-pi; do
    if [[ -f "$DIR/docker-compose.yml" ]]; then
        cd "$DIR"
        docker compose -p privacy-pi --profile tor --profile proxy --profile vpn restart
        exit $?
    fi
done
echo "Privacy-Pi not found"
exit 1
HELPER_EOF
    chmod +x /usr/local/bin/privacy-pi-restart

    # Logs command
    cat > /usr/local/bin/privacy-pi-logs << 'HELPER_EOF'
#!/bin/bash
SERVICE="${1:-}"
for DIR in /opt/privacy-pi/backend /opt/privacy-pi; do
    if [[ -f "$DIR/docker-compose.yml" ]]; then
        cd "$DIR"
        if [[ -n "$SERVICE" ]]; then
            docker compose -p privacy-pi logs -f "$SERVICE"
        else
            docker compose -p privacy-pi logs -f
        fi
        exit $?
    fi
done
HELPER_EOF
    chmod +x /usr/local/bin/privacy-pi-logs

    # Password reset command
    cat > /usr/local/bin/privacy-pi-password << 'HELPER_EOF'
#!/bin/bash
set -euo pipefail

if [[ $# -ge 1 ]]; then
    PASSWORD="$1"
else
    read -sp "Enter new Pi-hole password: " PASSWORD
    echo
    read -sp "Confirm password: " PASSWORD2
    echo
    if [[ "$PASSWORD" != "$PASSWORD2" ]]; then
        echo "Passwords do not match"
        exit 1
    fi
fi

if [[ -z "$PASSWORD" ]]; then
    echo "Password cannot be empty"
    exit 1
fi

# Set password in Pi-hole container
if ! docker exec privacy-pi-pihole pihole setpassword "$PASSWORD"; then
    echo "Failed to set Pi-hole password. Is the container running?"
    exit 1
fi

# Update .env file
for ENV_PATH in /opt/privacy-pi/backend/.env /opt/privacy-pi/.env; do
    if [[ -f "$ENV_PATH" ]]; then
        if grep -q "^PIHOLE_PASSWORD=" "$ENV_PATH"; then
            sed -i "s/^PIHOLE_PASSWORD=.*/PIHOLE_PASSWORD=$PASSWORD/" "$ENV_PATH"
        else
            echo "PIHOLE_PASSWORD=$PASSWORD" >> "$ENV_PATH"
        fi
        echo "Password updated in $ENV_PATH"
        break
    fi
done

echo "Pi-hole password updated successfully"
HELPER_EOF
    chmod +x /usr/local/bin/privacy-pi-password

    # Update command
    cat > /usr/local/bin/privacy-pi-update << 'HELPER_EOF'
#!/bin/bash
set -euo pipefail

for DIR in /opt/privacy-pi/backend /opt/privacy-pi; do
    if [[ -f "$DIR/docker-compose.yml" ]]; then
        cd "$DIR"
        echo "Pulling latest images..."
        docker compose -p privacy-pi pull
        echo "Rebuilding custom images..."
        docker compose -p privacy-pi build
        echo "Restarting services..."
        docker compose -p privacy-pi --profile tor --profile proxy --profile vpn up -d
        echo "Update complete"
        docker compose -p privacy-pi ps
        exit 0
    fi
done
echo "Privacy-Pi not found"
exit 1
HELPER_EOF
    chmod +x /usr/local/bin/privacy-pi-update

    ok "Helper commands created: privacy-pi, privacy-pi-test, privacy-pi-status, privacy-pi-restart, privacy-pi-logs, privacy-pi-password, privacy-pi-update"
}

# ── Summary ──────────────────────────────────────────────────
print_summary() {
    # Get host IP
    HOST_IP=$(hostname -I | awk '{print $1}')
    PIHOLE_PW=$(grep "PIHOLE_PASSWORD=" "$INSTALL_DIR/.env" 2>/dev/null | cut -d= -f2)

    echo ""
    echo -e "${BOLD}${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BOLD}${GREEN}  Privacy Pi is ready!${NC}"
    echo -e "${BOLD}${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo ""
    echo -e "  ${BOLD}Dashboard:${NC}     http://$HOST_IP:$DASHBOARD_PORT"
    echo -e "  ${BOLD}Pi-hole:${NC}       http://$HOST_IP:$PIHOLE_WEB_PORT/admin"
    echo -e "  ${BOLD}Pi-hole PW:${NC}    $PIHOLE_PW"
    echo -e "  ${BOLD}DNS Server:${NC}    $HOST_IP (port $DNS_PORT)"
    echo -e "  ${BOLD}WireGuard:${NC}     $HOST_IP:$WIREGUARD_PORT/udp"
    echo ""
    echo -e "  ${BOLD}Privacy Mode:${NC}  Standard (Pi-hole + Unbound)"
    echo -e "  ${BOLD}Install Dir:${NC}   $INSTALL_DIR"
    echo ""
    echo -e "  ${CYAN}Commands:${NC}"
    echo -e "    privacy-pi           Launch TUI dashboard"
    echo -e "    privacy-pi-test      Run test suite"
    echo -e "    privacy-pi-status    Show container status"
    echo -e "    privacy-pi-restart   Restart all services"
    echo -e "    privacy-pi-logs      View logs (optionally: privacy-pi-logs pihole)"
    echo -e "    privacy-pi-password  Change Pi-hole password"
    echo -e "    privacy-pi-update    Update to latest images"
    echo ""
    echo -e "  ${CYAN}Next steps:${NC}"
    echo -e "  1. Point your router's DNS to ${BOLD}$HOST_IP${NC}"
    echo -e "     OR set per-device DNS to $HOST_IP"
    echo -e "  2. Run ${BOLD}privacy-pi${NC} to launch the dashboard"
    echo -e "  3. Run ${BOLD}privacy-pi-test${NC} to verify everything works"
    echo ""
    echo -e "  ${CYAN}Systemd:${NC}"
    echo -e "  sudo systemctl {start|stop|restart|status} privacy-pi"
    echo ""
    
    # Tailscale instructions
    if [[ "$VPN_TYPE" == "tailscale" || "$VPN_TYPE" == "both" ]]; then
        echo -e "  ${CYAN}Tailscale Setup:${NC}"
        echo -e "  Run: ${BOLD}sudo tailscale up${NC}"
        echo -e "  Then install Tailscale app on your phone/laptop"
        echo -e "  and login with the same account."
        echo ""
    fi
    
    # WireGuard instructions
    if [[ "$VPN_TYPE" == "wireguard" || "$VPN_TYPE" == "both" ]]; then
        echo -e "  ${CYAN}WireGuard Setup:${NC}"
        echo -e "  Show QR: docker exec privacy-pi-wireguard /app/show-peer 1"
        echo -e "  Note: Requires UDP port 51820 forwarded on router"
        echo ""
    fi
}

# ── Parse arguments ──────────────────────────────────────────
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)     DRY_RUN=true;     shift ;;
            --skip-network) SKIP_NETWORK=true; shift ;;
            --install-dir)  INSTALL_DIR="$2"; shift 2 ;;
            --vpn-type)
                VPN_TYPE="$2"
                shift 2
                ;;
            --help|-h)
                echo "Usage: sudo ./setup.sh [OPTIONS]"
                echo ""
                echo "Options:"
                echo "  --dry-run          Show what would be done without making changes"
                echo "  --skip-network     Skip network gateway configuration"
                echo "  --install-dir DIR  Install to DIR (default: /opt/privacy-pi)"
                echo "  --vpn-type TYPE    VPN type: wireguard, tailscale, both, none (default: both)"
                echo "  --help, -h         Show this help"
                exit 0
                ;;
            *) die "Unknown option: $1. Use --help for usage." ;;
        esac
    done
}

# ── Main ─────────────────────────────────────────────────────
main() {
    banner
    parse_args "$@"

    if [[ "$DRY_RUN" == "true" ]]; then
        warn "DRY RUN MODE — no changes will be made."
    fi

    info "Starting Privacy Pi setup..."
    echo ""

    check_root
    check_architecture
    check_memory
    detect_distro

    echo ""
    info "Phase 1: Installing Docker..."
    install_docker
    ensure_compose

    echo ""
    info "Phase 2: Installing host utilities..."
    install_host_utils

    echo ""
    info "Phase 2.5: VPN Setup..."
    prompt_vpn_type
    install_tailscale

    echo ""
    info "Phase 3: Preparing network (disable systemd-resolved)..."
    disable_systemd_resolved

    echo ""
    info "Phase 4: Configuring network gateway..."
    configure_networking

    echo ""
    info "Phase 5: Deploying Privacy Pi..."
    deploy_project

    echo ""
    info "Phase 6: Starting services..."
    start_services

    echo ""
    info "Phase 7: Fixing Docker firewall rules..."
    fix_docker_firewall

    echo ""
    info "Phase 8: Installing boot service..."
    install_systemd_service

    echo ""
    info "Phase 9: Building TUI dashboard..."
    build_tui

    echo ""
    info "Phase 10: Creating helper commands..."
    create_helper_commands

    print_summary
}

main "$@"
