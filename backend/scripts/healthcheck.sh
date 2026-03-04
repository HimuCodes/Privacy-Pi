#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Health Check Script
# Checks all services and reports status
# ──────────────────────────────────────────────────────────────
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓${NC} $*"; }
fail() { echo -e "  ${RED}✗${NC} $*"; ERRORS=$((ERRORS + 1)); }
warn() { echo -e "  ${YELLOW}!${NC} $*"; }

ERRORS=0

echo "Privacy Pi Health Check"
echo "═══════════════════════"
echo ""

# ── Docker ───────────────────────────────────────────────────
echo "Docker:"
if docker info &>/dev/null; then
    pass "Docker daemon is running"
else
    fail "Docker daemon is not running"
fi

# ── Containers ───────────────────────────────────────────────
echo ""
echo "Containers:"
for svc in pihole unbound wireguard tor privoxy api; do
    container="privacy-pi-$svc"
    if docker ps --format '{{.Names}}' | grep -q "^${container}$"; then
        health=$(docker inspect --format='{{.State.Health.Status}}' "$container" 2>/dev/null || echo "no-healthcheck")
        case "$health" in
            healthy)        pass "$svc: running (healthy)" ;;
            unhealthy)      fail "$svc: running (UNHEALTHY)" ;;
            starting)       warn "$svc: running (starting up...)" ;;
            no-healthcheck) pass "$svc: running" ;;
            *)              warn "$svc: running (health: $health)" ;;
        esac
    else
        # Check if it's supposed to be running
        if docker ps -a --format '{{.Names}}' | grep -q "^${container}$"; then
            fail "$svc: stopped (container exists but not running)"
        else
            warn "$svc: not deployed (may be disabled in current mode)"
        fi
    fi
done

# ── DNS Chain ────────────────────────────────────────────────
echo ""
echo "DNS Resolution:"

# Test Pi-hole
if command -v dig &>/dev/null || command -v nslookup &>/dev/null; then
    if dig +short +time=3 @127.0.0.1 google.com &>/dev/null; then
        pass "Pi-hole DNS (port 53): resolving"
    else
        fail "Pi-hole DNS (port 53): NOT resolving"
    fi
else
    warn "dig/nslookup not installed — skipping DNS test"
fi

# Test ad blocking
if command -v dig &>/dev/null; then
    ad_result=$(dig +short +time=3 @127.0.0.1 ads.google.com 2>/dev/null || echo "")
    if [[ "$ad_result" == "0.0.0.0" ]] || [[ -z "$ad_result" ]]; then
        pass "Ad blocking: working (ads.google.com blocked)"
    else
        warn "Ad blocking: ads.google.com resolved to $ad_result (may not be blocked yet)"
    fi
fi

# ── Network ──────────────────────────────────────────────────
echo ""
echo "Network:"

# IP forwarding
if [[ "$(cat /proc/sys/net/ipv4/ip_forward)" == "1" ]]; then
    pass "IPv4 forwarding: enabled"
else
    warn "IPv4 forwarding: disabled (run setup.sh to enable)"
fi

# NAT rules
if iptables -t nat -L POSTROUTING -n 2>/dev/null | grep -q MASQUERADE; then
    pass "NAT masquerade: configured"
else
    warn "NAT masquerade: not configured"
fi

# ── System Resources ────────────────────────────────────────
echo ""
echo "System Resources:"

total_mem=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
avail_mem=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
used_pct=$(( (total_mem - avail_mem) * 100 / total_mem ))

if [[ $used_pct -lt 80 ]]; then
    pass "Memory: ${avail_mem}/${total_mem} MB available (${used_pct}% used)"
elif [[ $used_pct -lt 90 ]]; then
    warn "Memory: ${avail_mem}/${total_mem} MB available (${used_pct}% used) — consider lower privacy mode"
else
    fail "Memory: ${avail_mem}/${total_mem} MB available (${used_pct}% used) — CRITICAL"
fi

# CPU temp (Raspberry Pi)
if [[ -f /sys/class/thermal/thermal_zone0/temp ]]; then
    temp=$(awk '{printf "%.1f", $1/1000}' /sys/class/thermal/thermal_zone0/temp)
    if (( $(echo "$temp < 70" | bc -l 2>/dev/null || echo 1) )); then
        pass "CPU temperature: ${temp}°C"
    elif (( $(echo "$temp < 80" | bc -l 2>/dev/null || echo 1) )); then
        warn "CPU temperature: ${temp}°C (warm)"
    else
        fail "CPU temperature: ${temp}°C (THROTTLING likely)"
    fi
fi

# Disk usage
disk_pct=$(df / | awk 'NR==2 {print $5}' | tr -d '%')
if [[ $disk_pct -lt 80 ]]; then
    pass "Disk usage: ${disk_pct}%"
elif [[ $disk_pct -lt 90 ]]; then
    warn "Disk usage: ${disk_pct}%"
else
    fail "Disk usage: ${disk_pct}% — CRITICALLY LOW"
fi

# ── Summary ──────────────────────────────────────────────────
echo ""
if [[ $ERRORS -eq 0 ]]; then
    echo -e "${GREEN}All checks passed!${NC}"
else
    echo -e "${RED}${ERRORS} check(s) failed.${NC}"
fi

exit $ERRORS
