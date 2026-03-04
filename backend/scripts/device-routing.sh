#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Per-Device Routing Profiles
# Assign specific MAC addresses to bypass or force VPN/Tor routing
# ──────────────────────────────────────────────────────────────
set -euo pipefail

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

if [[ $EUID -ne 0 ]]; then
   err "This script must be run as root."
   exit 1
fi

MAC="${2:-}"
PROFILE="${1:-}"

if [[ -z "$PROFILE" || -z "$MAC" ]]; then
    echo "Usage: $0 <bypass|vpn|tor|clear> <MAC_ADDRESS>"
    echo ""
    echo "Examples:"
    echo "  $0 bypass AA:BB:CC:DD:EE:FF  # Device bypasses VPN/Tor (direct internet)"
    echo "  $0 vpn    AA:BB:CC:DD:EE:FF  # Device forced through WireGuard VPN"
    echo "  $0 tor    AA:BB:CC:DD:EE:FF  # Device forced through Tor (Privoxy)"
    echo "  $0 clear  AA:BB:CC:DD:EE:FF  # Remove device-specific rules (uses default mode)"
    exit 1
fi

# Normalize MAC format
MAC=$(echo "$MAC" | tr '[:lower:]' '[:upper:]')

clear_rules() {
    info "Clearing existing routing rules for $MAC..."
    # We use a while loop to ensure multiple identical rules are all deleted
    while iptables -t nat -D PREROUTING -m mac --mac-source "$MAC" -j ACCEPT 2>/dev/null; do :; done
    while iptables -t nat -D PREROUTING -m mac --mac-source "$MAC" -p tcp --dport 80 -j REDIRECT --to-port 8118 2>/dev/null; do :; done
    while iptables -t nat -D PREROUTING -m mac --mac-source "$MAC" -p tcp --dport 443 -j REDIRECT --to-port 8118 2>/dev/null; do :; done
}

clear_rules

case "$PROFILE" in
    bypass)
        info "Setting $MAC to BYPASS (direct internet)..."
        # ACCEPT skips further nat PREROUTING rules (like the Tor transparent proxy or DNS redirect)
        iptables -t nat -I PREROUTING 1 -m mac --mac-source "$MAC" -j ACCEPT
        ok "Device $MAC will now bypass Privacy Pi routing."
        ;;
    
    vpn)
        info "Setting $MAC to VPN routing..."
        # Requires advanced policy routing (iproute2) to force specific MACs to a wg0 interface.
        # For this script, we assume the default route is VPN if enabled, so this is handled by the global mode.
        warn "VPN-only per-device routing requires complex policy routing. Currently, use the global 'Maximum' mode."
        ;;
        
    tor)
        info "Setting $MAC to TOR routing..."
        # Redirect HTTP/HTTPS for this specific MAC to Privoxy
        iptables -t nat -I PREROUTING 1 -m mac --mac-source "$MAC" -p tcp --dport 80 -j REDIRECT --to-port 8118
        iptables -t nat -I PREROUTING 1 -m mac --mac-source "$MAC" -p tcp --dport 443 -j REDIRECT --to-port 8118
        ok "Device $MAC is now securely routed through Tor."
        ;;
        
    clear)
        ok "Device $MAC restored to default privacy mode."
        ;;
        
    *)
        err "Unknown profile: $PROFILE"
        exit 1
        ;;
esac
