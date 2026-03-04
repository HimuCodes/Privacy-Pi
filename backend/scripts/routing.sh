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

    # NAT masquerade
    iptables -t nat -C POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE 2>/dev/null || \
        iptables -t nat -A POSTROUTING -o "$PRIMARY_IF" -j MASQUERADE

    # Transparent DNS redirect — all DNS to Pi-hole
    iptables -t nat -C PREROUTING -i "$PRIMARY_IF" -p udp --dport 53 \
        -j REDIRECT --to-port "$DNS_PORT" 2>/dev/null || \
        iptables -t nat -A PREROUTING -i "$PRIMARY_IF" -p udp --dport 53 \
            -j REDIRECT --to-port "$DNS_PORT"

    iptables -t nat -C PREROUTING -i "$PRIMARY_IF" -p tcp --dport 53 \
        -j REDIRECT --to-port "$DNS_PORT" 2>/dev/null || \
        iptables -t nat -A PREROUTING -i "$PRIMARY_IF" -p tcp --dport 53 \
            -j REDIRECT --to-port "$DNS_PORT"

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
    iptables -t nat -D PREROUTING -i "$PRIMARY_IF" -p udp --dport 53 \
        -j REDIRECT --to-port "$DNS_PORT" 2>/dev/null || true
    iptables -t nat -D PREROUTING -i "$PRIMARY_IF" -p tcp --dport 53 \
        -j REDIRECT --to-port "$DNS_PORT" 2>/dev/null || true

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
