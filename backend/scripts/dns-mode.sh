#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — DNS Mode Switcher
# Swaps Unbound config between recursive, DoT, and DoH modes
# ──────────────────────────────────────────────────────────────
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/opt/privacy-pi}"
ENV_FILE="$INSTALL_DIR/.env"
UNBOUND_DIR="$INSTALL_DIR/configs/unbound"

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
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
    grep "^DNS_MODE=" "$ENV_FILE" 2>/dev/null | cut -d= -f2 || echo "recursive"
}

set_dns_mode() {
    local mode="$1"

    case "$mode" in
        recursive)
            info "Switching to ${BOLD}Recursive${NC} DNS (direct root server queries)."
            info "Most private — no third-party resolver. Unencrypted to root servers."
            cp "$UNBOUND_DIR/unbound.conf" "$UNBOUND_DIR/active.conf"

            # Stop cloudflared if running
            $COMPOSE_CMD stop cloudflared 2>/dev/null || true
            ;;

        dot)
            info "Switching to ${BOLD}DNS-over-TLS${NC} (Quad9 + Cloudflare)."
            info "Encrypted on port 853. ISP cannot see queries."
            cp "$UNBOUND_DIR/unbound-dot.conf" "$UNBOUND_DIR/active.conf"

            # Stop cloudflared if running (not needed for DoT)
            $COMPOSE_CMD stop cloudflared 2>/dev/null || true
            ;;

        doh)
            info "Switching to ${BOLD}DNS-over-HTTPS${NC} (via cloudflared proxy)."
            info "Encrypted on port 443. Harder to block than DoT."

            cp "$UNBOUND_DIR/unbound-doh.conf" "$UNBOUND_DIR/active.conf"

            # Start cloudflared
            $COMPOSE_CMD up -d cloudflared
            ;;

        *)
            err "Unknown DNS mode: $mode"
            echo "Available modes:"
            echo "  recursive  — Direct root server queries (most private, unencrypted)"
            echo "  dot        — DNS-over-TLS via Quad9+Cloudflare (encrypted, port 853)"
            echo "  doh        — DNS-over-HTTPS via cloudflared (encrypted, port 443)"
            exit 1
            ;;
    esac

    # Copy to the active Unbound config location and restart
    docker cp "$UNBOUND_DIR/active.conf" \
        privacy-pi-unbound:/opt/unbound/etc/unbound/unbound.conf 2>/dev/null || true

    # Restart Unbound to pick up new config
    $COMPOSE_CMD restart unbound

    # Update .env
    sed -i "s/^DNS_MODE=.*/DNS_MODE=$mode/" "$ENV_FILE"

    ok "DNS mode set to: $mode"

    # Verify DNS is working
    sleep 3
    if docker exec privacy-pi-pihole dig +short +time=3 @172.20.0.3 -p 5335 google.com &>/dev/null; then
        ok "DNS resolution verified — working!"
    else
        warn "DNS resolution may still be starting up. Check in a few seconds."
    fi
}

show_status() {
    local current
    current=$(get_current_mode)

    echo ""
    echo -e "${BOLD}DNS Mode Status${NC}"
    echo -e "───────────────────────────────────────"
    echo -e "Current mode: ${BOLD}$current${NC}"
    echo ""

    case "$current" in
        recursive)
            echo "  Method:    Direct root server queries"
            echo "  Encrypted: No (queries to root servers are plaintext)"
            echo "  Privacy:   Maximum (no third-party resolver)"
            echo "  Speed:     Fast (cached) / Slow (first query)"
            ;;
        dot)
            echo "  Method:    DNS-over-TLS (port 853)"
            echo "  Encrypted: Yes (TLS 1.3)"
            echo "  Providers: Quad9 (9.9.9.9), Cloudflare (1.1.1.1)"
            echo "  Privacy:   High (ISP cannot see queries)"
            ;;
        doh)
            echo "  Method:    DNS-over-HTTPS (port 443)"
            echo "  Encrypted: Yes (HTTPS)"
            echo "  Providers: Quad9, Cloudflare (via cloudflared)"
            echo "  Privacy:   High (indistinguishable from web traffic)"
            ;;
    esac
    echo ""
}

case "${1:-status}" in
    set)
        if [[ -z "${2:-}" ]]; then
            err "Usage: $0 set <recursive|dot|doh>"
            exit 1
        fi
        set_dns_mode "$2"
        ;;
    status)  show_status ;;
    current) get_current_mode ;;
    *)
        echo "Usage: $0 {set <recursive|dot|doh>|status|current}"
        exit 1
        ;;
esac
