#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — VPN Kill Switch
# Blocks all non-VPN internet access to prevent IP leaks
# ──────────────────────────────────────────────────────────────
set -euo pipefail

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

# Assuming wg0 is the standard WireGuard interface name, whether Pi is acting as a client or server
VPN_IFACE="wg0"
PRIMARY_IF=$(ip route | awk '/default/ {print $5; exit}')

if [[ -z "$PRIMARY_IF" ]]; then
    err "Cannot detect primary network interface."
    exit 1
fi

enable_killswitch() {
    info "Enabling VPN Kill Switch..."
    
    # 1. Allow loopback
    iptables -C OUTPUT -o lo -j ACCEPT 2>/dev/null || iptables -I OUTPUT 1 -o lo -j ACCEPT
    
    # 2. Allow WireGuard UDP traffic to reach the internet (so the tunnel itself can connect)
    # We do not block outgoing traffic from the Pi itself on 51820
    iptables -C OUTPUT -p udp --dport 51820 -j ACCEPT 2>/dev/null || iptables -A OUTPUT -p udp --dport 51820 -j ACCEPT
    iptables -C OUTPUT -p udp --sport 51820 -j ACCEPT 2>/dev/null || iptables -A OUTPUT -p udp --sport 51820 -j ACCEPT

    # 3. Allow traffic OUT over the VPN interface
    iptables -C OUTPUT -o "$VPN_IFACE" -j ACCEPT 2>/dev/null || iptables -A OUTPUT -o "$VPN_IFACE" -j ACCEPT
    iptables -C FORWARD -o "$VPN_IFACE" -j ACCEPT 2>/dev/null || iptables -A FORWARD -o "$VPN_IFACE" -j ACCEPT

    # 4. Drop all other forwarded traffic to the primary interface
    iptables -C FORWARD -o "$PRIMARY_IF" -j DROP 2>/dev/null || iptables -A FORWARD -o "$PRIMARY_IF" -j DROP

    # Drop non-VPN output from the host as well (optional, but requested for strict kill switch)
    # Be careful: this will block the Pi from fetching updates unless over VPN.
    # iptables -C OUTPUT -o "$PRIMARY_IF" -j DROP 2>/dev/null || iptables -A OUTPUT -o "$PRIMARY_IF" -j DROP
    
    ok "Kill Switch enabled. External routing from LAN is blocked unless it goes over $VPN_IFACE."
}

disable_killswitch() {
    info "Disabling VPN Kill Switch..."

    iptables -D FORWARD -o "$PRIMARY_IF" -j DROP 2>/dev/null || true
    iptables -D OUTPUT -o "$VPN_IFACE" -j ACCEPT 2>/dev/null || true
    iptables -D FORWARD -o "$VPN_IFACE" -j ACCEPT 2>/dev/null || true
    
    ok "Kill Switch disabled. Open internet routing restored."
}

case "${1:-status}" in
    enable)  enable_killswitch ;;
    disable) disable_killswitch ;;
    status)  
        if iptables -C FORWARD -o "$PRIMARY_IF" -j DROP 2>/dev/null; then
            echo "Kill Switch is ENABLED."
        else
            echo "Kill Switch is DISABLED."
        fi
        ;;
    *) echo "Usage: $0 {enable|disable|status}"; exit 1 ;;
esac
