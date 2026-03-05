#!/bin/bash
# Privacy-Pi Test Suite
# Run: ./test.sh

set -e

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

PI_IP="${PI_IP:-192.168.1.150}"
PIHOLE_API="http://localhost:8080"
BACKEND_API="http://localhost:3000"

# Load Pi-hole password from .env if available
if [ -f "/opt/privacy-pi/.env" ]; then
    PIHOLE_PASSWORD=$(grep -E '^PIHOLE_PASSWORD=' /opt/privacy-pi/.env | cut -d= -f2)
elif [ -f "./backend/.env" ]; then
    PIHOLE_PASSWORD=$(grep -E '^PIHOLE_PASSWORD=' ./backend/.env | cut -d= -f2)
fi
PIHOLE_PASSWORD="${PIHOLE_PASSWORD:-changeme}"

pass() { echo -e "${GREEN}✓ $1${NC}"; }
fail() { echo -e "${RED}✗ $1${NC}"; }
info() { echo -e "${YELLOW}→ $1${NC}"; }

echo "════════════════════════════════════════════"
echo "       PRIVACY-PI TEST SUITE"
echo "════════════════════════════════════════════"
echo ""

# ─────────────────────────────────────────────
# DOCKER CONTAINERS
# ─────────────────────────────────────────────
echo "▶ DOCKER CONTAINERS"
echo "─────────────────────────────────────────────"

for container in pihole unbound api; do
    if docker ps --format '{{.Names}}' | grep -q "privacy-pi-$container"; then
        status=$(docker inspect --format='{{.State.Health.Status}}' "privacy-pi-$container" 2>/dev/null || echo "running")
        pass "$container ($status)"
    else
        fail "$container not running"
    fi
done
echo ""

# ─────────────────────────────────────────────
# DNS RESOLUTION
# ─────────────────────────────────────────────
echo "▶ DNS RESOLUTION"
echo "─────────────────────────────────────────────"

# Local DNS
if dig @127.0.0.1 google.com +short +time=3 | grep -q '[0-9]'; then
    pass "Local DNS (127.0.0.1)"
else
    fail "Local DNS (127.0.0.1)"
fi

# Pi-hole DNS
if dig @172.20.0.2 google.com +short +time=3 | grep -q '[0-9]'; then
    pass "Pi-hole DNS (172.20.0.2)"
else
    fail "Pi-hole DNS (172.20.0.2)"
fi

# Unbound DNS
if docker exec privacy-pi-pihole dig @172.20.0.3 -p 5335 google.com +short +time=3 | grep -q '[0-9]'; then
    pass "Unbound DNS (172.20.0.3:5335)"
else
    fail "Unbound DNS (172.20.0.3:5335)"
fi

# External DNS (from Pi's perspective)
if dig @${PI_IP} google.com +short +time=3 2>/dev/null | grep -q '[0-9]'; then
    pass "External DNS (${PI_IP})"
else
    fail "External DNS (${PI_IP}) - test from another device"
fi
echo ""

# ─────────────────────────────────────────────
# AD BLOCKING
# ─────────────────────────────────────────────
echo "▶ AD BLOCKING"
echo "─────────────────────────────────────────────"

# Test blocked domain
blocked_result=$(dig @127.0.0.1 ads.google.com +short +time=3 2>/dev/null)
if [ -z "$blocked_result" ] || echo "$blocked_result" | grep -qE "^(0\.0\.0\.0|::)$"; then
    pass "Ad domain blocked (ads.google.com)"
else
    info "Ad domain NOT blocked: $blocked_result (may need blocklist update)"
fi

# Test another ad domain
blocked_result=$(dig @127.0.0.1 doubleclick.net +short +time=3 2>/dev/null)
if [ -z "$blocked_result" ] || echo "$blocked_result" | grep -qE "^(0\.0\.0\.0|::)$"; then
    pass "Ad domain blocked (doubleclick.net)"
else
    info "Ad domain NOT blocked: $blocked_result"
fi
echo ""

# ─────────────────────────────────────────────
# PI-HOLE API
# ─────────────────────────────────────────────
echo "▶ PI-HOLE API (v6)"
echo "─────────────────────────────────────────────"

# Pi-hole v6 requires authentication
auth_response=$(curl -s -X POST "${PIHOLE_API}/api/auth" \
    -H "Content-Type: application/json" \
    -d "{\"password\":\"${PIHOLE_PASSWORD}\"}" 2>/dev/null)

if echo "$auth_response" | grep -q '"valid":true'; then
    pass "Pi-hole auth successful"
    sid=$(echo "$auth_response" | grep -o '"sid":"[^"]*"' | cut -d'"' -f4)
    
    # Get stats with session
    pihole_stats=$(curl -s -H "X-FTL-SID: $sid" "${PIHOLE_API}/api/stats/summary" 2>/dev/null)
    if echo "$pihole_stats" | grep -q '"total"'; then
        queries=$(echo "$pihole_stats" | grep -o '"total":[0-9]*' | head -1 | cut -d: -f2)
        blocked=$(echo "$pihole_stats" | grep -o '"blocked":[0-9]*' | head -1 | cut -d: -f2)
        pass "Pi-hole stats (Queries: $queries, Blocked: $blocked)"
    else
        info "Pi-hole stats format changed"
    fi
else
    fail "Pi-hole auth failed (check PIHOLE_PASSWORD)"
fi
echo ""

# ─────────────────────────────────────────────
# BACKEND API
# ─────────────────────────────────────────────
echo "▶ BACKEND API"
echo "─────────────────────────────────────────────"

# Health check
if curl -s "${BACKEND_API}/api/health" 2>/dev/null | grep -qE "status.*healthy|healthy"; then
    pass "Health endpoint"
else
    fail "Health endpoint"
fi

# DNS mode - API returns "current" field
dns_mode=$(curl -s "${BACKEND_API}/api/dns-mode" 2>/dev/null)
if echo "$dns_mode" | grep -q '"current"'; then
    mode=$(echo "$dns_mode" | grep -o '"current":"[^"]*"' | cut -d'"' -f4)
    pass "DNS mode endpoint (mode: $mode)"
else
    fail "DNS mode endpoint"
fi

# Network map - API returns "devices" and "total"
network=$(curl -s "${BACKEND_API}/api/network/map" 2>/dev/null)
if echo "$network" | grep -q '"total"'; then
    count=$(echo "$network" | grep -o '"total":[0-9]*' | cut -d: -f2)
    pass "Network map endpoint ($count devices)"
else
    fail "Network map endpoint"
fi
echo ""

# ─────────────────────────────────────────────
# NETWORK / FIREWALL
# ─────────────────────────────────────────────
echo "▶ NETWORK / FIREWALL"
echo "─────────────────────────────────────────────"

# Port 53 listening
if ss -ulnp | grep -q ":53 "; then
    pass "Port 53 (DNS) listening"
else
    fail "Port 53 (DNS) not listening"
fi

# Port 8080 (Pi-hole web)
if ss -tlnp | grep -q ":8080 "; then
    pass "Port 8080 (Pi-hole web) listening"
else
    fail "Port 8080 (Pi-hole web) not listening"
fi

# Port 3000 (API)
if ss -tlnp | grep -q ":3000 "; then
    pass "Port 3000 (API) listening"
else
    fail "Port 3000 (API) not listening"
fi

# IP forwarding
if [ "$(cat /proc/sys/net/ipv4/ip_forward)" = "1" ]; then
    pass "IP forwarding enabled"
else
    fail "IP forwarding disabled"
fi

# Hairpin NAT
if iptables -t nat -L POSTROUTING -n 2>/dev/null | grep -q "MASQUERADE.*172.20.0.0"; then
    pass "Hairpin NAT rule present"
else
    info "Hairpin NAT rule missing (run fix-firewall.sh)"
fi
echo ""

# ─────────────────────────────────────────────
# DNS MODES (optional switch test)
# ─────────────────────────────────────────────
echo "▶ DNS MODE SWITCHING"
echo "─────────────────────────────────────────────"

info "Available modes: recursive, dot, doh"
info "To test mode switching: curl -X POST ${BACKEND_API}/api/dns-mode -H 'Content-Type: application/json' -d '{\"mode\":\"doh\"}'"
echo ""

# ─────────────────────────────────────────────
# SYSTEM RESOURCES
# ─────────────────────────────────────────────
echo "▶ SYSTEM RESOURCES"
echo "─────────────────────────────────────────────"

# Memory
mem_total=$(grep MemTotal /proc/meminfo | awk '{print $2}')
mem_avail=$(grep MemAvailable /proc/meminfo | awk '{print $2}')
mem_used_pct=$(awk "BEGIN {printf \"%.1f\", (($mem_total - $mem_avail) / $mem_total) * 100}")
info "Memory: ${mem_used_pct}% used"

# Disk
disk_used=$(df -h / | awk 'NR==2 {print $5}')
info "Disk: ${disk_used} used"

# Docker disk
docker_size=$(docker system df --format '{{.Size}}' 2>/dev/null | head -1 || echo "unknown")
info "Docker images: ${docker_size}"

# Uptime
uptime_str=$(uptime -p)
info "Uptime: ${uptime_str}"
echo ""

# ─────────────────────────────────────────────
# SUMMARY
# ─────────────────────────────────────────────
echo "════════════════════════════════════════════"
echo "       TEST COMPLETE"
echo "════════════════════════════════════════════"
echo ""
echo "To test from another device:"
echo "  1. Set device DNS to ${PI_IP}"
echo "  2. Run: dig @${PI_IP} google.com"
echo "  3. Visit: https://dnsleaktest.com"
echo ""
echo "To run TUI:"
echo "  /root/Privacy-Pi/tui/privacy-pi"
echo ""
