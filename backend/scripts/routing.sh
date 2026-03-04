#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Network Routing Configuration
# Configures the host as a home network gateway
# ──────────────────────────────────────────────────────────────
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

PRIMARY_IF=$(ip route | awk '/default/ {print $5; exit}')
DNS_PORT="${DNS_PORT:-53}"

if [[ -z "$PRIMARY_IF" ]]; then
    err "Cannot detect primary network interface."
    exit 1
fi

setup_gateway() {
    info "Configuring as network gateway on $PRIMARY_IF..."

    # Enable IP forwarding
    sysctl -w net.ipv4.ip_forward=1 >/dev/null
    sysctl -w net.ipv6.conf.all.forwarding=1 >/dev/null

    # Persist
    cat > /etc/sysctl.d/99-privacy-pi.conf <<EOF
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.rp_filter = 1
EOF

    # NAT masquerade for outbound traffic
    iptables -t nat -C POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE 2>/dev/null || \
        iptables -t nat -A POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE

    # Hairpin NAT: allow LAN clients to access Pi's external IP and reach containers
    # This is needed for DNS queries to the Pi's external IP to work
    local PI_SUBNET
    PI_SUBNET=$(ip -4 addr show "$PRIMARY_IF" | awk '/inet / {print $2}' | head -1)
    if [[ -n "$PI_SUBNET" ]]; then
        local DOCKER_NET="172.20.0.0/24"
        # Remove /XX suffix and replace last octet with 0/24 for subnet
        local LAN_NET
        LAN_NET=$(echo "$PI_SUBNET" | sed 's|\.[0-9]*/[0-9]*|.0/24|')
        iptables -t nat -C POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE
        info "Hairpin NAT: $LAN_NET -> $DOCKER_NET"
    fi

    # Clear any raw table rules that block container access
    # Docker's network isolation can add rules that prevent external access
    if command -v nft &>/dev/null; then
        nft flush chain ip raw PREROUTING 2>/dev/null || true
    fi

    # NOTE: We do NOT add REDIRECT rules here. Docker handles port forwarding
    # for Pi-hole (port 53) via its own DNAT rules. REDIRECT rules conflict
    # with Docker's port forwarding and break external DNS access.

    # Protect the Pi itself
    iptables -C INPUT -i lo -j ACCEPT 2>/dev/null || \
        iptables -A INPUT -i lo -j ACCEPT
    iptables -C INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
        iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

    ok "Gateway configured on $PRIMARY_IF"
}

teardown_gateway() {
    info "Removing gateway configuration..."

    iptables -t nat -D POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE 2>/dev/null || true
    
    # Remove hairpin NAT rules
    local PI_SUBNET
    PI_SUBNET=$(ip -4 addr show "$PRIMARY_IF" | awk '/inet / {print $2}' | head -1)
    if [[ -n "$PI_SUBNET" ]]; then
        local DOCKER_NET="172.20.0.0/24"
        local LAN_NET
        LAN_NET=$(echo "$PI_SUBNET" | sed 's|\.[0-9]*/[0-9]*|.0/24|')
        iptables -t nat -D POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE 2>/dev/null || true
    fi

    ok "Gateway rules removed."
}

show_rules() {
    echo "Current NAT rules:"
    iptables -t nat -L -n -v 2>/dev/null || echo "  (requires root)"
    echo ""
    echo "IP forwarding: $(cat /proc/sys/net/ipv4/ip_forward)"
}

case "${1:-setup}" in
    setup)    setup_gateway ;;
    teardown) teardown_gateway ;;
    show)     show_rules ;;
    *)        echo "Usage: $0 {setup|teardown|show}"; exit 1 ;;
esac
