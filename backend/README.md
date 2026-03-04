# Privacy Pi

Privacy Pi is an all-in-one privacy router that turns a Raspberry Pi (or any Linux system) into a network-wide privacy appliance. It combines multiple privacy tools into a single, easy-to-deploy Docker Compose stack with configurable privacy levels.

## Features

| Feature | Description |
|---------|-------------|
| **Pi-hole** | Network-wide ad and tracker blocking |
| **Unbound** | Recursive DNS resolver with DNSSEC (queries root servers directly — no third-party DNS) |
| **WireGuard** | VPN server with QR code peer provisioning |
| **Tor** | Anonymity network (SOCKS proxy + DNS) |
| **Privoxy** | HTTP privacy proxy — strips tracking headers, scrubs fingerprinting |
| **Privacy Modes** | 4 tiers: Standard → Enhanced → Maximum → Paranoid |
| **Dashboard API** | REST API for service management, stats, and mode switching |

## Privacy Modes

| Mode | Services | RAM Usage | Speed Impact |
|------|----------|-----------|--------------|
| **Standard** | Pi-hole + Unbound | ~350 MB | None |
| **Enhanced** | + Privoxy + WireGuard | ~550 MB | Low |
| **Maximum** | + Tor (DNS only) | ~800 MB | Moderate |
| **Paranoid** | + Tor (all traffic) | ~800 MB | High |

## Requirements

- **Hardware**: Raspberry Pi 5 (2 GB+), Pi 4 (4 GB+), or any Linux system
- **OS**: Debian/Ubuntu, Arch/Manjaro, Fedora/RHEL, or openSUSE
- **Architecture**: ARM64, x86_64, or ARMv7
- **Network**: Ethernet recommended for router use

## Quick Install

```bash
# Clone the repository
git clone https://github.com/himucodes/privacy-pi.git
cd privacy-pi

# Run the installer (single script — handles everything)
sudo ./setup.sh
```

The setup script will:
1. Detect your Linux distribution and install Docker
2. Configure your system as a network gateway (IP forwarding, NAT)
3. Deploy all services via Docker Compose
4. Start in **Standard** mode (Pi-hole + Unbound — lowest RAM)
5. Install a systemd service for auto-start on boot

### Install Options

```bash
sudo ./setup.sh --help
sudo ./setup.sh --dry-run          # Preview without making changes
sudo ./setup.sh --skip-network     # Skip gateway/NAT configuration
sudo ./setup.sh --install-dir /opt/my-dir  # Custom install directory
```

## Post-Installation

### Access Points

| Service | URL |
|---------|-----|
| Dashboard API | `http://<pi-ip>:3000` |
| Pi-hole Admin | `http://<pi-ip>:8080/admin` |
| WireGuard VPN | `<pi-ip>:51820/udp` |

### Switch Privacy Modes

```bash
# Via CLI
sudo /opt/privacy-pi/scripts/privacy-mode.sh set enhanced
sudo /opt/privacy-pi/scripts/privacy-mode.sh list
sudo /opt/privacy-pi/scripts/privacy-mode.sh status

# Via API
curl -X POST http://localhost:3000/api/privacy-mode \
  -H 'Content-Type: application/json' \
  -d '{"mode": "enhanced"}'
```

### Health Check

```bash
sudo /opt/privacy-pi/scripts/healthcheck.sh
```

### Point Your Network to Privacy Pi

**Option A — Per device**: Set your device's DNS to your Pi's IP address.

**Option B — Whole network**: In your router's DHCP settings, set the DNS server to your Pi's IP. All devices on the network will automatically use Privacy Pi.

## API Endpoints

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/health` | Overall system health |
| GET | `/api/status` | All service statuses |
| GET | `/api/stats` | Resource usage (RAM, CPU per container) |
| GET | `/api/privacy-mode` | Current mode + available modes |
| POST | `/api/privacy-mode` | Switch privacy mode `{"mode": "enhanced"}` |
| POST | `/api/service/:name/:action` | Start/stop/restart a service |
| GET | `/api/logs/:service` | Container logs |
| GET | `/api/pihole/stats` | Pi-hole blocking statistics |
| GET | `/api/wireguard/peers` | List VPN peers |
| GET | `/api/wireguard/qr/:peerNum` | Get peer config + QR code |
| GET | `/api/system` | System info (IP, Docker, uptime) |

## Project Structure

```
Privacy-Pi-main/
├── setup.sh                    # Single install script (multi-distro)
├── docker-compose.yml          # Microservice architecture
├── .env                        # Configuration (ports, memory limits, passwords)
├── configs/
│   ├── privacy-modes.json      # Privacy mode definitions
│   ├── pihole/adlists.list     # Ad block lists (tiered)
│   ├── unbound/unbound.conf    # Recursive DNS config
│   ├── tor/torrc + Dockerfile  # Tor SOCKS/DNS proxy
│   ├── privoxy/config + Dockerfile  # HTTP privacy proxy
│   └── wireguard/              # VPN keys (auto-generated)
├── scripts/
│   ├── privacy-mode.sh         # Mode switcher CLI
│   ├── healthcheck.sh          # System health checker
│   └── routing.sh              # NAT/gateway manager
├── api/
│   ├── server.js               # Express API (Dockerode)
│   ├── Dockerfile              # Node.js Alpine
│   └── package.json
└── README.md
```

## Managing Services

```bash
# View running containers
cd /opt/privacy-pi && docker compose ps

# View logs
docker compose logs -f pihole
docker compose logs -f --tail 50 unbound

# Restart everything
sudo systemctl restart privacy-pi

# Stop everything
sudo systemctl stop privacy-pi
```

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## License

GPL-3.0
