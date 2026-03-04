#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Privacy Mode Switcher
# Manages which containers run based on the selected privacy level
# ──────────────────────────────────────────────────────────────
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/opt/privacy-pi}"
COMPOSE_FILE="$INSTALL_DIR/docker-compose.yml"
ENV_FILE="$INSTALL_DIR/.env"
MODES_FILE="$INSTALL_DIR/configs/privacy-modes.json"

# Colours
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'
RED='\033[0;31m'; BOLD='\033[1m'; NC='\033[0m'

info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

# Detect compose command
if docker compose version &>/dev/null; then
    COMPOSE_CMD="docker compose"
else
    COMPOSE_CMD="docker-compose"
fi

cd "$INSTALL_DIR"

get_current_mode() {
    grep "^PRIVACY_MODE=" "$ENV_FILE" 2>/dev/null | cut -d= -f2 || echo "standard"
}

set_mode() {
    local mode="$1"

    # Validate mode exists
    if ! jq -e ".modes.$mode" "$MODES_FILE" &>/dev/null; then
        err "Unknown privacy mode: $mode"
        echo "Available modes: $(jq -r '.modes | keys[]' "$MODES_FILE" | tr '\n' ' ')"
        exit 1
    fi

    local mode_name
    mode_name=$(jq -r ".modes.$mode.name" "$MODES_FILE")
    local estimated_ram
    estimated_ram=$(jq -r ".modes.$mode.estimated_ram_mb" "$MODES_FILE")
    local warning
    warning=$(jq -r ".modes.$mode.warning // empty" "$MODES_FILE")

    info "Switching to ${BOLD}$mode_name${NC} mode (est. ${estimated_ram} MB RAM)..."

    if [[ -n "$warning" ]]; then
        warn "$warning"
    fi

    # Check available memory
    local avail_mem
    avail_mem=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
    if [[ $estimated_ram -gt $avail_mem ]]; then
        warn "Estimated RAM ($estimated_ram MB) exceeds available ($avail_mem MB)."
        warn "Performance may be degraded. Consider a lower mode."
    fi

    # Get list of services to enable
    local services_to_start=()
    local services_to_stop=()

    for svc in pihole unbound wireguard tor privoxy; do
        local enabled
        enabled=$(jq -r ".modes.$mode.services.$svc.enabled" "$MODES_FILE")
        if [[ "$enabled" == "true" ]]; then
            services_to_start+=("$svc")
        else
            services_to_stop+=("$svc")
        fi
    done

    # Always include the API
    services_to_start+=("api")

    # Stop services that should be off in this mode
    for svc in "${services_to_stop[@]}"; do
        if $COMPOSE_CMD ps --format json 2>/dev/null | grep -q "\"$svc\"" || \
           docker ps --format '{{.Names}}' | grep -q "privacy-pi-$svc"; then
            info "Stopping $svc..."
            $COMPOSE_CMD stop "$svc" 2>/dev/null || true
            $COMPOSE_CMD rm -f "$svc" 2>/dev/null || true
        fi
    done

    # Update Privoxy config based on mode
    local tor_forwarding
    tor_forwarding=$(jq -r ".modes.$mode.privoxy.tor_forwarding // false" "$MODES_FILE")
    update_privoxy_config "$tor_forwarding"

    # Start services for this mode
    info "Starting services: ${services_to_start[*]}"
    $COMPOSE_CMD up -d "${services_to_start[@]}"

    # Update .env
    sed -i "s/^PRIVACY_MODE=.*/PRIVACY_MODE=$mode/" "$ENV_FILE"

    # Apply iptables rules based on routing mode
    local routing
    routing=$(jq -r ".modes.$mode.routing" "$MODES_FILE")
    apply_routing "$routing"

    # Update adlists based on the new mode in the background
    # (Sleep ensures Pi-hole container is fully up after restart)
    info "Triggering adlist update in background..."
    (sleep 5 && "$INSTALL_DIR/scripts/update-adlists.sh" >> /var/log/privacy-pi-adlists.log 2>&1) &

    ok "Switched to $mode_name mode."
    $COMPOSE_CMD ps
}

update_privoxy_config() {
    local tor_forwarding="$1"
    local privoxy_config="$INSTALL_DIR/configs/privoxy/config"

    if [[ "$tor_forwarding" == "true" ]]; then
        # Enable Tor forwarding
        sed -i 's|^# *forward-socks5.*|forward-socks5  /  172.20.0.5:9050  .|' "$privoxy_config" 2>/dev/null || true
        sed -i 's|^forward  / *\.|# forward  /  .|' "$privoxy_config" 2>/dev/null || true
    else
        # Direct forwarding (no Tor)
        sed -i 's|^forward-socks5.*|# forward-socks5  /  172.20.0.5:9050  .|' "$privoxy_config" 2>/dev/null || true
        sed -i 's|^# *forward  / *\.|forward  /  .|' "$privoxy_config" 2>/dev/null || true
    fi
}

apply_routing() {
    local mode="$1"

    # Update Tor DNS wiring if requested by the mode
    local dns_upstream
    dns_upstream=$(jq -r ".modes.$mode.dns.upstream" "$MODES_FILE")
    local unbound_dir="$INSTALL_DIR/configs/unbound"
    
    if [[ "$dns_upstream" == "tor-dns" ]]; then
        info "Wiring DNS to route through Tor (Maximum anonymity)..."
        cp "$unbound_dir/unbound-tor.conf" "$unbound_dir/custom/unbound.conf" 2>/dev/null || true
        $COMPOSE_CMD restart unbound 2>/dev/null || true
    else
        # Restore normal DNS mode
        info "Restoring standard DNS configuration..."
        local current_dns
        current_dns=$(grep "^DNS_MODE=" "$ENV_FILE" 2>/dev/null | cut -d= -f2 || echo "recursive")
        bash "$INSTALL_DIR/scripts/dns-mode.sh" set "$current_dns" >/dev/null 2>&1 || true
    fi

    case "$mode" in
        direct)
            info "Routing: direct internet access"
            # Remove any Tor transparent proxy rules
            iptables -t nat -D OUTPUT -p tcp --dport 80 -j REDIRECT --to-port 8118 2>/dev/null || true
            iptables -t nat -D OUTPUT -p tcp --dport 443 -j REDIRECT --to-port 8118 2>/dev/null || true
            ;;
        vpn)
            info "Routing: traffic through WireGuard VPN"
            ;;
        tor)
            info "Routing: traffic through Tor (via Privoxy)"

            warn "Speed will be significantly reduced."
            ;;
    esac
}

show_status() {
    local current_mode
    current_mode=$(get_current_mode)
    local mode_name
    mode_name=$(jq -r ".modes.$current_mode.name" "$MODES_FILE" 2>/dev/null || echo "$current_mode")
    local mode_desc
    mode_desc=$(jq -r ".modes.$current_mode.description" "$MODES_FILE" 2>/dev/null || echo "")

    echo ""
    echo -e "${BOLD}Privacy Pi Status${NC}"
    echo -e "─────────────────────────────────────────"
    echo -e "Mode:        ${BOLD}$mode_name${NC}"
    echo -e "Description: $mode_desc"
    echo ""
    $COMPOSE_CMD ps
    echo ""

    # Memory usage
    echo -e "${BOLD}Container Memory Usage:${NC}"
    docker stats --no-stream --format "  {{.Name}}: {{.MemUsage}}" \
        $(docker ps --filter "name=privacy-pi" --format "{{.Names}}") 2>/dev/null || true
}

list_modes() {
    echo -e "${BOLD}Available Privacy Modes:${NC}"
    echo ""
    jq -r '.modes | to_entries[] | "  \(.key):\t\(.value.name) — \(.value.description) [\(.value.estimated_ram_mb) MB RAM]"' \
        "$MODES_FILE"
    echo ""
    echo -e "Current: ${BOLD}$(get_current_mode)${NC}"
}

# ── CLI ──────────────────────────────────────────────────────
case "${1:-status}" in
    set)
        if [[ -z "${2:-}" ]]; then
            err "Usage: $0 set <mode>"
            list_modes
            exit 1
        fi
        set_mode "$2"
        ;;
    status)  show_status ;;
    list)    list_modes ;;
    current) get_current_mode ;;
    *)
        echo "Usage: $0 {set <mode>|status|list|current}"
        exit 1
        ;;
esac
