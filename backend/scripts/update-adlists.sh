#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────
# Privacy Pi — Adlist Updater
# Updates Pi-hole gravity.db based on the active privacy mode
# ──────────────────────────────────────────────────────────────
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/opt/privacy-pi}"
ENV_FILE="$INSTALL_DIR/.env"
MODES_FILE="$INSTALL_DIR/configs/privacy-modes.json"
ADLISTS_DIR="$INSTALL_DIR/configs/pihole"

CYAN='\033[0;36m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

cd "$INSTALL_DIR"

if ! docker ps --format '{{.Names}}' | grep -q "^privacy-pi-pihole$"; then
    err "Pi-hole container is not running."
    exit 1
fi

mode=$(grep "^PRIVACY_MODE=" "$ENV_FILE" 2>/dev/null | cut -d= -f2 || echo "standard")
info "Current privacy mode: $mode"

# Get adlist tiers for this mode
tiers=$(jq -r ".modes.\"$mode\".pihole_lists[]" "$MODES_FILE" 2>/dev/null || echo "standard")

info "Active adlist tiers: $(echo "$tiers" | tr '\n' ' ')"

# Collect all unique URLs from the selected tier files
temp_urls=$(mktemp)
for tier in $tiers; do
    list_file="$ADLISTS_DIR/adlists.${tier}.list"
    if [[ -f "$list_file" ]]; then
        grep -E -v "^(#|[[:space:]]*$)" "$list_file" >> "$temp_urls"
    else
        echo -e "${YELLOW}[WARN]${NC}  List file not found: $list_file"
    fi
done

# Deduplicate
urls=$(sort -u "$temp_urls")
rm -f "$temp_urls"

count=$(echo "$urls" | grep -c "^" || true)
info "Found $count unique adlist URLs."

# Build SQL statements to update Pi-hole's gravity.db
# Pi-hole 5+ stores adlists in /etc/pihole/gravity.db
sql_commands="BEGIN TRANSACTION; DELETE FROM adlist;"
while IFS= read -r url; do
    if [[ -n "$url" ]]; then
        sql_commands="$sql_commands INSERT INTO adlist (address, enabled, comment) VALUES ('$url', 1, 'Privacy Pi $mode mode');"
    fi
done <<< "$urls"
sql_commands="$sql_commands COMMIT;"

info "Updating Pi-hole database..."
docker exec privacy-pi-pihole sqlite3 /etc/pihole/gravity.db "$sql_commands"

info "Updating Gravity (this may take a minute)..."
docker exec privacy-pi-pihole pihole -g

ok "Adlists updated successfully!"
