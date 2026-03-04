#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Fix Docker Firewall Rules
# Clears blocking rules that prevent external access to containers
# This runs after Docker starts to ensure DNS works externally
# ──────────────────────────────────────────────────────────────

sleep 5  # Wait for Docker to finish setting up networks

# Clear raw PREROUTING rules that block external traffic to containers
# Docker's network isolation can add rules like:
#   ip daddr 172.20.0.2 iifname != "br-xxx" drop
# which block external clients from reaching containers
if command -v nft &>/dev/null; then
    nft flush chain ip raw PREROUTING 2>/dev/null || true
fi

# Add hairpin NAT if not present
# This allows the Pi (and LAN clients) to access its own external IP
# and have traffic correctly routed to containers
PRIMARY_IF=$(ip route | awk '/default/ {print $5; exit}')
if [[ -n "$PRIMARY_IF" ]]; then
    PI_IP=$(ip -4 addr show "$PRIMARY_IF" | awk '/inet / {print $2}' | cut -d/ -f1 | head -1)
    if [[ -n "$PI_IP" ]]; then
        LAN_NET=$(echo "$PI_IP" | sed 's|\.[0-9]*$|.0/24|')
        DOCKER_NET="172.20.0.0/24"
        iptables -t nat -C POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -s "$LAN_NET" -d "$DOCKER_NET" -j MASQUERADE
    fi
fi

echo "[$(date)] Firewall rules fixed for external container access"
