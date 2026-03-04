#!/bin/bash
# ═══════════════════════════════════════════════════════════════════════════
#  Privacy-Pi Single-Script Installer
#  Fully automated setup for fresh DietPi/Raspberry Pi OS installation
# ═══════════════════════════════════════════════════════════════════════════
set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

print_banner() {
    echo -e "${CYAN}"
    cat << 'EOF'
    ██████╗ ██████╗ ██╗██╗   ██╗ █████╗  ██████╗██╗   ██╗    ██████╗ ██╗
    ██╔══██╗██╔══██╗██║██║   ██║██╔══██╗██╔════╝╚██╗ ██╔╝    ██╔══██╗██║
    ██████╔╝██████╔╝██║██║   ██║███████║██║      ╚████╔╝     ██████╔╝██║
    ██╔═══╝ ██╔══██╗██║╚██╗ ██╔╝██╔══██║██║       ╚██╔╝      ██╔═══╝ ██║
    ██║     ██║  ██║██║ ╚████╔╝ ██║  ██║╚██████╗   ██║       ██║     ██║
    ╚═╝     ╚═╝  ╚═╝╚═╝  ╚═══╝  ╚═╝  ╚═╝ ╚═════╝   ╚═╝       ╚═╝     ╚═╝

    Privacy-First Network Router & DNS Server
EOF
    echo -e "${NC}"
}

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[✓]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[!]${NC} $1"; }
log_error() { echo -e "${RED}[✗]${NC} $1"; }

# ═══════════════════════════════════════════════════════════════════════════
#  PRE-FLIGHT CHECKS
# ═══════════════════════════════════════════════════════════════════════════
check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        exit 1
    fi
}

check_architecture() {
    ARCH=$(uname -m)
    if [[ "$ARCH" != "aarch64" && "$ARCH" != "armv7l" && "$ARCH" != "x86_64" ]]; then
        log_error "Unsupported architecture: $ARCH"
        exit 1
    fi
    log_info "Architecture: $ARCH"
}

check_network() {
    if ! ping -c 1 -W 3 8.8.8.8 &>/dev/null; then
        log_error "No network connectivity"
        exit 1
    fi
    log_success "Network connectivity OK"
}

# Get the primary network interface and IP
detect_network() {
    PRIMARY_IFACE=$(ip route | grep default | awk '{print $5}' | head -1)
    PRIMARY_IP=$(ip -4 addr show "$PRIMARY_IFACE" | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1)
    GATEWAY=$(ip route | grep default | awk '{print $3}' | head -1)
    
    if [[ -z "$PRIMARY_IP" ]]; then
        log_error "Could not detect IP address"
        exit 1
    fi
    
    log_info "Network interface: $PRIMARY_IFACE"
    log_info "IP address: $PRIMARY_IP"
    log_info "Gateway: $GATEWAY"
}

# ═══════════════════════════════════════════════════════════════════════════
#  PROMPT FOR PASSWORD
# ═══════════════════════════════════════════════════════════════════════════
prompt_password() {
    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${CYAN}  ONE PASSWORD FOR EVERYTHING                                  ${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════════════════════════${NC}"
    echo ""
    echo "This password will be used for:"
    echo "  • Pi-hole web interface"
    echo "  • Dashboard API authentication"
    echo ""
    
    while true; do
        read -sp "Enter password: " PASSWORD
        echo
        read -sp "Confirm password: " PASSWORD_CONFIRM
        echo
        
        if [[ "$PASSWORD" != "$PASSWORD_CONFIRM" ]]; then
            log_error "Passwords do not match, try again"
            continue
        fi
        
        if [[ ${#PASSWORD} -lt 8 ]]; then
            log_error "Password must be at least 8 characters"
            continue
        fi
        
        break
    done
    
    log_success "Password set"
}

# ═══════════════════════════════════════════════════════════════════════════
#  INSTALL DEPENDENCIES
# ═══════════════════════════════════════════════════════════════════════════
install_dependencies() {
    log_info "Updating system packages..."
    apt-get update -qq
    
    log_info "Installing dependencies..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
        curl \
        git \
        ca-certificates \
        gnupg \
        lsb-release \
        iptables \
        dnsutils \
        jq \
        net-tools \
        > /dev/null 2>&1
    
    log_success "Dependencies installed"
}

install_docker() {
    if command -v docker &>/dev/null; then
        log_success "Docker already installed"
        return
    fi
    
    log_info "Installing Docker..."
    
    # Add Docker's official GPG key
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    chmod a+r /etc/apt/keyrings/docker.gpg
    
    # Add the repository
    echo \
      "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian \
      $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
      tee /etc/apt/sources.list.d/docker.list > /dev/null
    
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
        docker-ce \
        docker-ce-cli \
        containerd.io \
        docker-compose-plugin \
        > /dev/null 2>&1
    
    # Enable and start Docker
    systemctl enable docker
    systemctl start docker
    
    log_success "Docker installed"
}

# ═══════════════════════════════════════════════════════════════════════════
#  SETUP PROJECT
# ═══════════════════════════════════════════════════════════════════════════
INSTALL_DIR="/opt/privacy-pi"

setup_project() {
    log_info "Setting up Privacy-Pi..."
    
    # Clone or copy the project
    if [[ -d "$INSTALL_DIR" ]]; then
        log_warn "Existing installation found, backing up..."
        mv "$INSTALL_DIR" "${INSTALL_DIR}.backup.$(date +%Y%m%d%H%M%S)"
    fi
    
    # Check if we're running from the repo directory
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [[ -f "$SCRIPT_DIR/backend/docker-compose.yml" ]]; then
        log_info "Installing from local repository..."
        cp -r "$SCRIPT_DIR" "$INSTALL_DIR"
    else
        log_info "Cloning Privacy-Pi repository..."
        git clone --depth 1 https://github.com/privacy-pi/Privacy-Pi.git "$INSTALL_DIR"
    fi
    
    cd "$INSTALL_DIR/backend"
    log_success "Project setup complete"
}

configure_env() {
    log_info "Configuring environment..."
    
    # Create .env file with user's password
    cat > "$INSTALL_DIR/backend/.env" << EOF
# ═══════════════════════════════════════════════════════════════════════════
# Privacy-Pi Configuration - Generated by installer
# ═══════════════════════════════════════════════════════════════════════════

# ── General ──────────────────────────────────────────────────
TZ=$(timedatectl show --property=Timezone --value 2>/dev/null || echo "UTC")
INSTALL_DIR=$INSTALL_DIR
PRIVACY_MODE=standard
DNS_MODE=recursive

# ── Network ──────────────────────────────────────────────────
PRIMARY_IP=$PRIMARY_IP
PRIMARY_IFACE=$PRIMARY_IFACE

# ── Pi-hole ──────────────────────────────────────────────────
PIHOLE_PASSWORD=$PASSWORD
PIHOLE_DNS=unbound#5335
PIHOLE_WEB_PORT=8080
DHCP_PORT=67

# ── WireGuard ────────────────────────────────────────────────
WIREGUARD_PORT=51820
WG_PEERS=3
WG_DEFAULT_ADDRESS=10.13.13.0
WG_ALLOWED_IPS=0.0.0.0/0
WG_INTERNAL_SUBNET=10.13.13.0/24
WG_PEERDNS=10.13.13.1

# ── Tor ──────────────────────────────────────────────────────
TOR_SOCKS_PORT=9050
TOR_DNS_PORT=5353

# ── Privoxy ──────────────────────────────────────────────────
PRIVOXY_PORT=8118

# ── Dashboard API ────────────────────────────────────────────
DASHBOARD_PORT=3000

# ── Memory limits (tuned for 2 GB Pi 5) ─────────────────────
MEM_PIHOLE=256m
MEM_UNBOUND=96m
MEM_WIREGUARD=128m
MEM_TOR=128m
MEM_PRIVOXY=64m
MEM_API=128m
MEM_CLOUDFLARED=48m
MEM_WATCHTOWER=64m
MEM_TUI=64m
EOF
    
    log_success "Environment configured"
}

# ═══════════════════════════════════════════════════════════════════════════
#  CONFIGURE SYSTEM
# ═══════════════════════════════════════════════════════════════════════════
configure_system() {
    log_info "Configuring system..."
    
    # Enable IP forwarding
    echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/99-privacy-pi.conf
    sysctl -p /etc/sysctl.d/99-privacy-pi.conf > /dev/null
    
    # Stop systemd-resolved if running (conflicts with Pi-hole on port 53)
    if systemctl is-active --quiet systemd-resolved; then
        log_info "Disabling systemd-resolved (conflicts with Pi-hole)..."
        systemctl stop systemd-resolved
        systemctl disable systemd-resolved
        
        # Update /etc/resolv.conf to use a real DNS server temporarily
        echo "nameserver 8.8.8.8" > /etc/resolv.conf
    fi
    
    # Create systemd service for startup
    cat > /etc/systemd/system/privacy-pi.service << EOF
[Unit]
Description=Privacy-Pi Network Services
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$INSTALL_DIR/backend
ExecStart=/usr/bin/docker compose -p privacy-pi --profile tor --profile proxy up -d
ExecStop=/usr/bin/docker compose -p privacy-pi down
TimeoutStartSec=300

[Install]
WantedBy=multi-user.target
EOF
    
    systemctl daemon-reload
    systemctl enable privacy-pi.service
    
    log_success "System configured"
}

# ═══════════════════════════════════════════════════════════════════════════
#  BUILD AND START SERVICES
# ═══════════════════════════════════════════════════════════════════════════
build_and_start() {
    log_info "Building containers (this may take 5-10 minutes)..."
    
    cd "$INSTALL_DIR/backend"
    
    # Build all containers
    docker compose -p privacy-pi build --quiet
    
    log_info "Starting services..."
    
    # Start core services first
    docker compose -p privacy-pi up -d pihole unbound
    sleep 10
    
    # Start API
    docker compose -p privacy-pi up -d api
    sleep 5
    
    # Start Tor and Privoxy
    docker compose -p privacy-pi --profile tor --profile proxy up -d
    sleep 10
    
    log_success "Services started"
}

# ═══════════════════════════════════════════════════════════════════════════
#  CONFIGURE FIREWALL
# ═══════════════════════════════════════════════════════════════════════════
configure_firewall() {
    log_info "Configuring firewall rules..."
    
    # Run the fix-firewall script
    if [[ -f "$INSTALL_DIR/backend/scripts/fix-firewall.sh" ]]; then
        chmod +x "$INSTALL_DIR/backend/scripts/fix-firewall.sh"
        bash "$INSTALL_DIR/backend/scripts/fix-firewall.sh"
    fi
    
    log_success "Firewall configured"
}

# ═══════════════════════════════════════════════════════════════════════════
#  CREATE HELPER SCRIPTS
# ═══════════════════════════════════════════════════════════════════════════
create_helpers() {
    log_info "Creating helper commands..."
    
    # TUI launcher
    cat > /usr/local/bin/privacy-pi << 'EOF'
#!/bin/bash
cd /opt/privacy-pi/tui
./privacy-pi
EOF
    chmod +x /usr/local/bin/privacy-pi
    
    # Test suite launcher
    cat > /usr/local/bin/privacy-pi-test << 'EOF'
#!/bin/bash
cd /opt/privacy-pi/tui
./privacy-pi-test
EOF
    chmod +x /usr/local/bin/privacy-pi-test
    
    # Status command
    cat > /usr/local/bin/privacy-pi-status << 'EOF'
#!/bin/bash
docker ps --format "table {{.Names}}\t{{.Status}}" | grep -E "NAMES|privacy-pi"
EOF
    chmod +x /usr/local/bin/privacy-pi-status
    
    # Restart command
    cat > /usr/local/bin/privacy-pi-restart << 'EOF'
#!/bin/bash
cd /opt/privacy-pi/backend
docker compose -p privacy-pi --profile tor --profile proxy restart
EOF
    chmod +x /usr/local/bin/privacy-pi-restart
    
    log_success "Helper commands created"
}

# ═══════════════════════════════════════════════════════════════════════════
#  BUILD TUI
# ═══════════════════════════════════════════════════════════════════════════
build_tui() {
    log_info "Building TUI dashboard..."
    
    cd "$INSTALL_DIR/backend"
    
    # Build TUI container and extract binary
    docker compose -p privacy-pi --profile tui build --quiet tui
    
    # Extract TUI binary from container
    mkdir -p "$INSTALL_DIR/tui"
    docker run --rm -v "$INSTALL_DIR/tui:/out" privacy-pi-tui sh -c "cp /app/privacy-pi /app/privacy-pi-test /out/"
    chmod +x "$INSTALL_DIR/tui/privacy-pi" "$INSTALL_DIR/tui/privacy-pi-test"
    
    log_success "TUI built"
}

# ═══════════════════════════════════════════════════════════════════════════
#  VERIFY INSTALLATION
# ═══════════════════════════════════════════════════════════════════════════
verify_installation() {
    log_info "Verifying installation..."
    
    local errors=0
    
    # Check containers
    for container in privacy-pi-pihole privacy-pi-unbound privacy-pi-api; do
        if docker ps --format '{{.Names}}' | grep -q "^${container}$"; then
            log_success "Container $container running"
        else
            log_error "Container $container not running"
            ((errors++))
        fi
    done
    
    # Check DNS
    sleep 5
    if dig @127.0.0.1 google.com +short &>/dev/null; then
        log_success "DNS resolution working"
    else
        log_warn "DNS resolution not working yet (may take a minute)"
    fi
    
    # Check API
    if curl -s http://localhost:3000/health | grep -q "ok"; then
        log_success "API responding"
    else
        log_warn "API not responding yet"
    fi
    
    if [[ $errors -eq 0 ]]; then
        return 0
    else
        return 1
    fi
}

# ═══════════════════════════════════════════════════════════════════════════
#  PRINT COMPLETION INFO
# ═══════════════════════════════════════════════════════════════════════════
print_completion() {
    echo ""
    echo -e "${GREEN}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${GREEN}  INSTALLATION COMPLETE!                                        ${NC}"
    echo -e "${GREEN}═══════════════════════════════════════════════════════════════${NC}"
    echo ""
    echo -e "${CYAN}Your Privacy-Pi is ready!${NC}"
    echo ""
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│  ACCESS POINTS                                              │"
    echo "├─────────────────────────────────────────────────────────────┤"
    echo "│  Pi-hole Web:    http://${PRIMARY_IP}:8080/admin           │"
    echo "│  Dashboard API:  http://${PRIMARY_IP}:3000                 │"
    echo "│  DNS Server:     ${PRIMARY_IP}                             │"
    echo "│  Tor SOCKS:      ${PRIMARY_IP}:9050                        │"
    echo "│  HTTP Proxy:     ${PRIMARY_IP}:8118 (via Tor)              │"
    echo "└─────────────────────────────────────────────────────────────┘"
    echo ""
    echo -e "${CYAN}Commands:${NC}"
    echo "  privacy-pi           - Launch terminal dashboard"
    echo "  privacy-pi-test      - Run test suite"
    echo "  privacy-pi-status    - Show container status"
    echo "  privacy-pi-restart   - Restart all services"
    echo ""
    echo -e "${CYAN}To use Privacy-Pi as your DNS:${NC}"
    echo "  Set your device's DNS server to: ${PRIMARY_IP}"
    echo ""
    echo -e "${CYAN}To use Tor proxy:${NC}"
    echo "  SOCKS5: ${PRIMARY_IP}:9050"
    echo "  HTTP:   ${PRIMARY_IP}:8118"
    echo ""
    echo -e "${YELLOW}Pi-hole password: (the one you entered during setup)${NC}"
    echo ""
}

# ═══════════════════════════════════════════════════════════════════════════
#  MAIN
# ═══════════════════════════════════════════════════════════════════════════
main() {
    print_banner
    
    echo ""
    log_info "Starting Privacy-Pi installation..."
    echo ""
    
    # Pre-flight
    check_root
    check_architecture
    check_network
    detect_network
    
    # Get password
    prompt_password
    
    echo ""
    log_info "Installing components (this will take several minutes)..."
    echo ""
    
    # Install
    install_dependencies
    install_docker
    setup_project
    configure_env
    configure_system
    build_and_start
    build_tui
    configure_firewall
    create_helpers
    
    # Verify
    echo ""
    verify_installation
    
    # Done
    print_completion
}

# Run main
main "$@"
