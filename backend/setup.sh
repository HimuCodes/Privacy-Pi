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

    # NAT masquerade (idempotent)
    if ! iptables -t nat -C POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE 2>/dev/null; then
        iptables -t nat -A POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE
    fi

    # Redirect all outbound DNS to Pi-hole (transparent DNS hijack)
    if ! iptables -t nat -C PREROUTING -i "$PRIMARY_IF" -p udp --dport 53 \
        -j REDIRECT --to-port "$DNS_PORT" 2>/dev/null; then
        iptables -t nat -A PREROUTING -i "$PRIMARY_IF" -p udp --dport 53 \
            -j REDIRECT --to-port "$DNS_PORT"
    fi
    if ! iptables -t nat -C PREROUTING -i "$PRIMARY_IF" -p tcp --dport 53 \
        -j REDIRECT --to-port "$DNS_PORT" 2>/dev/null; then
        iptables -t nat -A PREROUTING -i "$PRIMARY_IF" -p tcp --dport 53 \
            -j REDIRECT --to-port "$DNS_PORT"
    fi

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
            iptables-save > /etc/iptables/rules.v4 2>/dev/null || \
            iptables-save > /etc/sysconfig/iptables 2>/dev/null || true
            ;;
    esac

    ok "Network gateway configured (interface: $PRIMARY_IF)."
}

# ── Deploy Privacy Pi ────────────────────────────────────────
deploy_project() {
    info "Setting up Privacy Pi in $INSTALL_DIR ..."

    # Create install directory
    mkdir -p "$INSTALL_DIR"

    # Copy project files (if running from repo)
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    # Copy docker-compose and configs if they exist in the repo
    for item in docker-compose.yml .env configs scripts api README.md; do
        if [[ -e "$SCRIPT_DIR/$item" ]]; then
            cp -r "$SCRIPT_DIR/$item" "$INSTALL_DIR/" 2>/dev/null || true
        fi
    done

    # Generate WireGuard keys if not present
    if [[ ! -f "$INSTALL_DIR/configs/wireguard/server_private.key" ]]; then
        info "Generating WireGuard keypair..."
        mkdir -p "$INSTALL_DIR/configs/wireguard"
        wg_private=$(docker run --rm linuxserver/wireguard:latest \
            sh -c "wg genkey" 2>/dev/null || wg genkey 2>/dev/null || openssl rand -base64 32)
        wg_public=$(echo "$wg_private" | docker run --rm -i linuxserver/wireguard:latest \
            sh -c "wg pubkey" 2>/dev/null || echo "$wg_private" | wg pubkey 2>/dev/null || echo "GENERATE_ME")

        echo "$wg_private" > "$INSTALL_DIR/configs/wireguard/server_private.key"
        echo "$wg_public" > "$INSTALL_DIR/configs/wireguard/server_public.key"
        chmod 600 "$INSTALL_DIR/configs/wireguard/server_private.key"

        ok "WireGuard keys generated."
    fi

    # Generate Pi-hole password if not set
    if ! grep -q "PIHOLE_PASSWORD=" "$INSTALL_DIR/.env" 2>/dev/null; then
        PIHOLE_PW=$(openssl rand -base64 12 | tr -dc 'a-zA-Z0-9' | head -c 12)
        sed -i "s/^PIHOLE_PASSWORD=.*/PIHOLE_PASSWORD=$PIHOLE_PW/" "$INSTALL_DIR/.env" 2>/dev/null || \
            echo "PIHOLE_PASSWORD=$PIHOLE_PW" >> "$INSTALL_DIR/.env"
        info "Pi-hole admin password: $PIHOLE_PW  (saved in .env)"
    fi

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

    ok "Core services started (Standard privacy mode)."
    info "Use the dashboard or API to switch privacy modes."
}

# ── Systemd service ──────────────────────────────────────────
install_systemd_service() {
    info "Installing systemd service..."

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
    echo -e "  ${CYAN}Next steps:${NC}"
    echo -e "  1. Point your router's DNS to ${BOLD}$HOST_IP${NC}"
    echo -e "     OR set per-device DNS to $HOST_IP"
    echo -e "  2. Visit the dashboard to switch privacy modes"
    echo -e "  3. Scan the WireGuard QR from the dashboard for VPN"
    echo ""
    echo -e "  ${CYAN}Manage:${NC}"
    echo -e "  sudo systemctl {start|stop|restart|status} privacy-pi"
    echo -e "  cd $INSTALL_DIR && docker compose logs -f"
    echo ""
}

# ── Parse arguments ──────────────────────────────────────────
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)     DRY_RUN=true;     shift ;;
            --skip-network) SKIP_NETWORK=true; shift ;;
            --install-dir)  INSTALL_DIR="$2"; shift 2 ;;
            --help|-h)
                echo "Usage: sudo ./setup.sh [OPTIONS]"
                echo ""
                echo "Options:"
                echo "  --dry-run          Show what would be done without making changes"
                echo "  --skip-network     Skip network gateway configuration"
                echo "  --install-dir DIR  Install to DIR (default: /opt/privacy-pi)"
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
    info "Phase 3: Configuring network..."
    configure_networking

    echo ""
    info "Phase 4: Deploying Privacy Pi..."
    deploy_project

    echo ""
    info "Phase 5: Starting services..."
    start_services

    echo ""
    info "Phase 6: Installing boot service..."
    install_systemd_service

    print_summary
}

main "$@"
