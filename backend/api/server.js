// ──────────────────────────────────────────────────────────────
// Privacy Pi — Dashboard API Server
// Manages Docker containers, privacy modes, and system status
// ──────────────────────────────────────────────────────────────
const express = require('express');
const cors = require('cors');
const Docker = require('dockerode');
const { execSync, exec } = require('child_process');
const fs = require('fs');
const path = require('path');
const QRCode = require('qrcode');

const app = express();
const port = process.env.PORT || 3000;
const docker = new Docker({ socketPath: '/var/run/docker.sock' });

app.use(cors());
app.use(express.json());

// ── Config paths ────────────────────────────────────────────
const MODES_FILE = process.env.MODES_FILE || '/opt/privacy-pi/configs/privacy-modes.json';
const ENV_FILE = process.env.ENV_FILE || '/opt/privacy-pi/.env';

// ── Helper functions ────────────────────────────────────────
const CONTAINER_PREFIX = 'privacy-pi-';
const SERVICE_NAMES = ['pihole', 'unbound', 'wireguard', 'tor', 'privoxy', 'cloudflared', 'api'];

const DNS_MODES = {
    recursive: {
        name: 'Recursive',
        description: 'Direct root server queries. Most private — no third-party resolver. Unencrypted to root servers.',
        encrypted: false,
        providers: ['Root DNS servers'],
    },
    dot: {
        name: 'DNS-over-TLS',
        description: 'Encrypted DNS via TLS (port 853). ISP cannot see your queries.',
        encrypted: true,
        providers: ['Quad9 (9.9.9.9)', 'Cloudflare (1.1.1.1)'],
    },
    doh: {
        name: 'DNS-over-HTTPS',
        description: 'Encrypted DNS via HTTPS (port 443). Indistinguishable from normal web traffic.',
        encrypted: true,
        providers: ['Quad9', 'Cloudflare'],
        extra_container: 'cloudflared',
    },
};

function getDnsMode() {
    try {
        const envContent = fs.readFileSync(ENV_FILE, 'utf8');
        const match = envContent.match(/^DNS_MODE=(.+)$/m);
        return match ? match[1].trim() : 'recursive';
    } catch {
        return 'recursive';
    }
}

function setDnsModeInEnv(mode) {
    try {
        let envContent = fs.readFileSync(ENV_FILE, 'utf8');
        if (envContent.match(/^DNS_MODE=/m)) {
            envContent = envContent.replace(/^DNS_MODE=.*/m, `DNS_MODE=${mode}`);
        } else {
            envContent += `\nDNS_MODE=${mode}\n`;
        }
        fs.writeFileSync(ENV_FILE, envContent);
    } catch (err) {
        console.error('Failed to update DNS_MODE in .env:', err.message);
    }
}

function getPrivacyModes() {
    try {
        return JSON.parse(fs.readFileSync(MODES_FILE, 'utf8'));
    } catch (err) {
        console.error('Failed to read modes file:', err.message);
        return { modes: {}, default_mode: 'standard' };
    }
}

function getCurrentMode() {
    try {
        const envContent = fs.readFileSync(ENV_FILE, 'utf8');
        const match = envContent.match(/^PRIVACY_MODE=(.+)$/m);
        return match ? match[1].trim() : 'standard';
    } catch {
        return 'standard';
    }
}

function setModeInEnv(mode) {
    try {
        let envContent = fs.readFileSync(ENV_FILE, 'utf8');
        if (envContent.match(/^PRIVACY_MODE=/m)) {
            envContent = envContent.replace(/^PRIVACY_MODE=.*/m, `PRIVACY_MODE=${mode}`);
        } else {
            envContent += `\nPRIVACY_MODE=${mode}\n`;
        }
        fs.writeFileSync(ENV_FILE, envContent);
    } catch (err) {
        console.error('Failed to update .env:', err.message);
    }
}

async function getContainerInfo(serviceName) {
    const containerName = CONTAINER_PREFIX + serviceName;
    try {
        const container = docker.getContainer(containerName);
        const info = await container.inspect();
        return {
            name: serviceName,
            status: info.State.Status,
            running: info.State.Running,
            health: info.State.Health ? info.State.Health.Status : 'no-healthcheck',
            started_at: info.State.StartedAt,
            image: info.Config.Image,
            memory_limit: info.HostConfig.Memory
                ? `${Math.round(info.HostConfig.Memory / 1024 / 1024)}MB`
                : 'unlimited',
        };
    } catch (err) {
        return {
            name: serviceName,
            status: 'not-found',
            running: false,
            health: 'unknown',
        };
    }
}

async function getContainerStats(serviceName) {
    const containerName = CONTAINER_PREFIX + serviceName;
    try {
        const container = docker.getContainer(containerName);
        const stats = await container.stats({ stream: false });

        const memUsage = stats.memory_stats.usage || 0;
        const memLimit = stats.memory_stats.limit || 1;
        const cpuDelta = stats.cpu_stats.cpu_usage.total_usage - stats.precpu_stats.cpu_usage.total_usage;
        const systemDelta = stats.cpu_stats.system_cpu_usage - stats.precpu_stats.system_cpu_usage;
        const cpuPercent = systemDelta > 0
            ? ((cpuDelta / systemDelta) * (stats.cpu_stats.online_cpus || 1) * 100).toFixed(2)
            : 0;

        return {
            name: serviceName,
            memory_usage_mb: Math.round(memUsage / 1024 / 1024),
            memory_limit_mb: Math.round(memLimit / 1024 / 1024),
            memory_percent: ((memUsage / memLimit) * 100).toFixed(1),
            cpu_percent: cpuPercent,
        };
    } catch {
        return { name: serviceName, error: 'unavailable' };
    }
}

function runCommand(command) {
    return new Promise((resolve, reject) => {
        exec(command, { timeout: 15000 }, (error, stdout, stderr) => {
            if (error) {
                reject(new Error(stderr || error.message));
                return;
            }
            resolve(stdout.trim());
        });
    });
}

// ── API Routes ──────────────────────────────────────────────

// Health endpoint
app.get('/api/health', async (req, res) => {
    try {
        const containers = await Promise.all(
            SERVICE_NAMES.map(getContainerInfo)
        );
        const running = containers.filter(c => c.running);
        const unhealthy = containers.filter(c => c.health === 'unhealthy');

        res.json({
            status: unhealthy.length > 0 ? 'degraded' : 'healthy',
            mode: getCurrentMode(),
            services_running: running.length,
            services_total: SERVICE_NAMES.length,
            unhealthy: unhealthy.map(c => c.name),
            uptime: process.uptime(),
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Get all service statuses
app.get('/api/status', async (req, res) => {
    try {
        const containers = await Promise.all(
            SERVICE_NAMES.map(getContainerInfo)
        );
        res.json({
            mode: getCurrentMode(),
            services: containers,
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Get resource usage stats
app.get('/api/stats', async (req, res) => {
    try {
        // Get stats for running containers only
        const infos = await Promise.all(SERVICE_NAMES.map(getContainerInfo));
        const running = infos.filter(c => c.running).map(c => c.name);
        const stats = await Promise.all(running.map(getContainerStats));

        // System info
        let systemInfo = {};
        try {
            const memInfo = fs.readFileSync('/proc/meminfo', 'utf8');
            const totalMatch = memInfo.match(/MemTotal:\s+(\d+)/);
            const availMatch = memInfo.match(/MemAvailable:\s+(\d+)/);
            systemInfo = {
                total_ram_mb: totalMatch ? Math.round(parseInt(totalMatch[1]) / 1024) : null,
                available_ram_mb: availMatch ? Math.round(parseInt(availMatch[1]) / 1024) : null,
            };
        } catch { /* not available inside container */ }

        res.json({
            mode: getCurrentMode(),
            containers: stats,
            system: systemInfo,
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Get / set DNS encryption mode
app.get('/api/dns-mode', (req, res) => {
    const current = getDnsMode();
    res.json({
        current,
        current_info: DNS_MODES[current] || DNS_MODES.recursive,
        available: DNS_MODES,
    });
});

app.post('/api/dns-mode', async (req, res) => {
    const { mode } = req.body;
    if (!mode || !DNS_MODES[mode]) {
        return res.status(400).json({
            error: `Invalid DNS mode: ${mode}`,
            available: Object.keys(DNS_MODES),
        });
    }

    const modeInfo = DNS_MODES[mode];

    try {
        // Map mode to config file name
        const configMap = {
            recursive: 'unbound.conf',
            dot: 'unbound-dot.conf',
            doh: 'unbound-doh.conf',
        };

        const configFile = configMap[mode];

        // Copy the appropriate config into the Unbound container
        const unboundContainer = docker.getContainer(CONTAINER_PREFIX + 'unbound');

        // Use docker exec to swap the config
        // The configs are bind-mounted at /etc/unbound/custom/
        // We copy the right one to the active location
        const execCopy = await unboundContainer.exec({
            Cmd: ['sh', '-c', `cp /etc/unbound/custom/${configFile} /etc/unbound/unbound.conf 2>/dev/null || true`],
            AttachStdout: true,
            AttachStderr: true,
        });
        await execCopy.start();

        // Manage cloudflared container
        if (mode === 'doh') {
            // Start cloudflared if not running
            try {
                const cf = docker.getContainer(CONTAINER_PREFIX + 'cloudflared');
                const cfInfo = await cf.inspect();
                if (!cfInfo.State.Running) {
                    await cf.start();
                    console.log('Started cloudflared for DoH');
                }
            } catch {
                console.warn('cloudflared container not found — run docker compose with --profile doh');
            }
        } else {
            // Stop cloudflared if running (not needed for recursive/dot)
            try {
                const cf = docker.getContainer(CONTAINER_PREFIX + 'cloudflared');
                const cfInfo = await cf.inspect();
                if (cfInfo.State.Running) {
                    await cf.stop();
                    console.log('Stopped cloudflared (not needed for ' + mode + ')');
                }
            } catch { /* not running, fine */ }
        }

        // Restart Unbound to pick up new config
        await unboundContainer.restart();

        setDnsModeInEnv(mode);

        res.json({
            success: true,
            mode,
            name: modeInfo.name,
            description: modeInfo.description,
            encrypted: modeInfo.encrypted,
            providers: modeInfo.providers,
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Get / set privacy mode
app.get('/api/privacy-mode', (req, res) => {
    const modes = getPrivacyModes();
    const current = getCurrentMode();
    res.json({
        current,
        available: modes.modes,
    });
});

app.post('/api/privacy-mode', async (req, res) => {
    const { mode } = req.body;
    if (!mode) {
        return res.status(400).json({ error: 'Missing "mode" in request body' });
    }

    const modes = getPrivacyModes();
    if (!modes.modes[mode]) {
        return res.status(400).json({
            error: `Invalid mode: ${mode}`,
            available: Object.keys(modes.modes),
        });
    }

    const modeConfig = modes.modes[mode];

    try {
        // Stop services that should be off
        for (const [svc, config] of Object.entries(modeConfig.services)) {
            const containerName = CONTAINER_PREFIX + svc;
            if (!config.enabled) {
                try {
                    const container = docker.getContainer(containerName);
                    const info = await container.inspect();
                    if (info.State.Running) {
                        await container.stop();
                        console.log(`Stopped ${svc}`);
                    }
                } catch { /* container doesn't exist, that's fine */ }
            }
        }

        // Start services that should be on
        for (const [svc, config] of Object.entries(modeConfig.services)) {
            const containerName = CONTAINER_PREFIX + svc;
            if (config.enabled) {
                try {
                    const container = docker.getContainer(containerName);
                    const info = await container.inspect();
                    if (!info.State.Running) {
                        await container.start();
                        console.log(`Started ${svc}`);
                    }
                } catch {
                    console.warn(`Container ${svc} not found — may need docker compose up`);
                }
            }
        }

        setModeInEnv(mode);

        res.json({
            success: true,
            mode,
            name: modeConfig.name,
            description: modeConfig.description,
            estimated_ram_mb: modeConfig.estimated_ram_mb,
            warning: modeConfig.warning || null,
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Manage individual services
app.post('/api/service/:name/:action', async (req, res) => {
    const { name, action } = req.params;

    if (!SERVICE_NAMES.includes(name)) {
        return res.status(400).json({
            error: `Invalid service: ${name}`,
            available: SERVICE_NAMES,
        });
    }

    if (!['start', 'stop', 'restart'].includes(action)) {
        return res.status(400).json({ error: 'Action must be: start, stop, restart' });
    }

    const containerName = CONTAINER_PREFIX + name;

    try {
        const container = docker.getContainer(containerName);

        switch (action) {
            case 'start':
                await container.start();
                break;
            case 'stop':
                await container.stop();
                break;
            case 'restart':
                await container.restart();
                break;
        }

        res.json({
            success: true,
            service: name,
            action,
            message: `${name} ${action}ed successfully`,
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Get container logs
app.get('/api/logs/:service', async (req, res) => {
    const { service } = req.params;
    const lines = parseInt(req.query.lines) || 100;

    if (!SERVICE_NAMES.includes(service)) {
        return res.status(400).json({ error: `Invalid service: ${service}` });
    }

    const containerName = CONTAINER_PREFIX + service;

    try {
        const container = docker.getContainer(containerName);
        const logs = await container.logs({
            stdout: true,
            stderr: true,
            tail: lines,
            timestamps: true,
        });

        // Docker logs come as a Buffer with header bytes
        const logStr = logs.toString('utf8')
            .split('\n')
            .map(line => line.replace(/^.{8}/, '').trim()) // strip Docker log header
            .filter(line => line.length > 0)
            .join('\n');

        res.json({ service, logs: logStr, lines });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Pi-hole specific stats (proxied from Pi-hole admin API)
app.get('/api/pihole/stats', async (req, res) => {
    try {
        const fetch = globalThis.fetch || (await import('node-fetch')).default;
        const response = await fetch('http://172.20.0.2/admin/api.php?summaryRaw');
        const data = await response.json();
        res.json(data);
    } catch (err) {
        res.json({ error: 'Pi-hole API unavailable', message: err.message });
    }
});

// VPN Kill switch management
app.post('/api/network/killswitch/:action', async (req, res) => {
    const { action } = req.params;
    if (!['enable', 'disable', 'status'].includes(action)) {
        return res.status(400).json({ error: 'Action must be enable, disable, or status' });
    }

    try {
        const scriptPath = path.join('/opt/privacy-pi/scripts', `vpn-killswitch.sh`);
        const output = await runCommand(`${scriptPath} ${action}`);
        res.json({ action, output });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Trigger Pi-hole adlist update (rebuilds gravity.db based on current privacy mode)
app.post('/api/pihole/update-lists', async (req, res) => {
    try {
        const scriptPath = path.join('/opt/privacy-pi/scripts', 'update-adlists.sh');

        // Execute background update, return success immediately since it takes ~60s
        exec(`"${scriptPath}" > /var/log/privacy-pi-adlists.log 2>&1 &`, (error) => {
            if (error) {
                console.error(`Error triggering adlist update: ${error}`);
            }
        });

        res.json({
            success: true,
            message: 'Adlist update triggered in the background. Check logs for completion.'
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Get bandwidth usage (requires vnstat installed on host)
app.get('/api/stats/bandwidth', async (req, res) => {
    try {
        const output = await runCommand('vnstat --json');
        res.json(JSON.parse(output));
    } catch (err) {
        res.json({ error: 'vnStat unavailable. Ensure vnstat is installed on host.', message: err.message });
    }
});

// Run network speedtest
app.get('/api/stats/speedtest', async (req, res) => {
    try {
        // speedtest-cli takes ~15-30s to run
        const output = await runCommand('speedtest-cli --json');
        res.json(JSON.parse(output));
    } catch (err) {
        res.status(500).json({ error: 'Speedtest failed or not installed', message: err.message });
    }
});

// WireGuard peer management
app.get('/api/wireguard/peers', async (req, res) => {
    try {
        const containerName = CONTAINER_PREFIX + 'wireguard';
        const container = docker.getContainer(containerName);

        const execInstance = await container.exec({
            Cmd: ['wg', 'show', 'wg0'],
            AttachStdout: true,
            AttachStderr: true,
        });

        const stream = await execInstance.start();
        let output = '';

        await new Promise((resolve, reject) => {
            stream.on('data', chunk => { output += chunk.toString(); });
            stream.on('end', resolve);
            stream.on('error', reject);
        });

        // Parse wg show output
        const peers = [];
        const peerBlocks = output.split('peer:').slice(1);
        for (const block of peerBlocks) {
            const lines = block.trim().split('\n');
            const peer = { public_key: lines[0].trim() };
            for (const line of lines.slice(1)) {
                const [key, ...vals] = line.trim().split(':');
                if (key && vals.length) {
                    peer[key.trim().replace(/\s+/g, '_')] = vals.join(':').trim();
                }
            }
            peers.push(peer);
        }

        res.json({ peers });
    } catch (err) {
        res.json({ peers: [], error: err.message });
    }
});

// Generate WireGuard peer QR code
app.get('/api/wireguard/qr/:peerNum', async (req, res) => {
    const peerNum = parseInt(req.params.peerNum) || 1;

    try {
        const containerName = CONTAINER_PREFIX + 'wireguard';
        const container = docker.getContainer(containerName);

        // Read the peer config file
        const execInstance = await container.exec({
            Cmd: ['cat', `/config/peer${peerNum}/peer${peerNum}.conf`],
            AttachStdout: true,
            AttachStderr: true,
        });

        const stream = await execInstance.start();
        let configContent = '';

        await new Promise((resolve, reject) => {
            stream.on('data', chunk => {
                // Strip Docker exec header bytes
                configContent += chunk.toString().replace(/^.{8}/, '');
            });
            stream.on('end', resolve);
            stream.on('error', reject);
        });

        if (!configContent.includes('[Interface]')) {
            return res.status(404).json({ error: `Peer ${peerNum} config not found` });
        }

        const qrDataUrl = await QRCode.toDataURL(configContent.trim());

        res.json({
            peer: peerNum,
            config: configContent.trim(),
            qr: qrDataUrl,
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Network Map (Combines ARP, DHCP, and WireGuard for a unified device view)
app.get('/api/network/map', async (req, res) => {
    try {
        const devices = [];

        // 1. Get host ARP/neighbor cache
        try {
            const arpOut = await runCommand('ip -4 neighbor show');
            const lines = arpOut.split('\n');
            for (const line of lines) {
                const parts = line.trim().split(' ');
                if (parts.length >= 5 && parts[1] === 'dev') {
                    devices.push({
                        ip: parts[0],
                        mac: parts[4],
                        interface: parts[2],
                        source: 'arp',
                        status: parts[parts.length - 1] // REACHABLE, STALE, etc.
                    });
                }
            }
        } catch { /* ignore if ip cmd fails */ }

        // 2. Try to get Pi-hole DHCP leases if enabled
        try {
            const piholeContainer = docker.getContainer(CONTAINER_PREFIX + 'pihole');
            const execDhcp = await piholeContainer.exec({
                Cmd: ['cat', '/etc/pihole/dhcp.leases'],
                AttachStdout: true,
            });
            const stream = await execDhcp.start();
            let dhcpOut = '';
            await new Promise((resolve) => {
                stream.on('data', chunk => { dhcpOut += chunk.toString().replace(/^.{8}/, ''); });
                stream.on('end', resolve);
                stream.on('error', resolve);
            });

            const dhcpLines = dhcpOut.trim().split('\n');
            for (const line of dhcpLines) {
                if (!line) continue;
                const [expiry, mac, ip, hostname, clientId] = line.split(' ');

                // Merge with existing or add new
                const existing = devices.find(d => d.mac === mac || d.ip === ip);
                if (existing) {
                    existing.hostname = hostname !== '*' ? hostname : existing.hostname;
                    existing.source += ',dhcp';
                } else {
                    devices.push({ ip, mac, hostname: hostname !== '*' ? hostname : null, source: 'dhcp', status: 'active' });
                }
            }
        } catch { /* DHCP might be off */ }

        res.json({ devices, total: devices.length });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// ── Tor API Routes ───────────────────────────────────────────

// Get Tor status and circuit info
app.get('/api/tor/status', async (req, res) => {
    try {
        const containerName = CONTAINER_PREFIX + 'tor';
        const container = docker.getContainer(containerName);
        
        let torRunning = false;
        let health = 'unknown';
        
        try {
            const info = await container.inspect();
            torRunning = info.State.Running;
            health = info.State.Health ? info.State.Health.Status : 'no-healthcheck';
        } catch {
            return res.json({
                enabled: false,
                running: false,
                message: 'Tor container not found. Start with: docker compose --profile tor up -d'
            });
        }

        if (!torRunning) {
            return res.json({
                enabled: false,
                running: false,
                health,
                message: 'Tor container exists but not running'
            });
        }

        // Get external IP through Tor
        let torIP = null;
        let exitNode = null;
        try {
            const execCheck = await container.exec({
                Cmd: ['curl', '-s', '--socks5', '127.0.0.1:9050', '--max-time', '10', 'https://check.torproject.org/api/ip'],
                AttachStdout: true,
                AttachStderr: true,
            });
            const stream = await execCheck.start();
            let output = '';
            await new Promise((resolve) => {
                stream.on('data', chunk => { output += chunk.toString().replace(/^.{8}/gm, ''); });
                stream.on('end', resolve);
                stream.on('error', resolve);
            });
            
            try {
                const ipData = JSON.parse(output.trim());
                torIP = ipData.IP;
                if (ipData.IsTor) {
                    exitNode = 'Active';
                }
            } catch { /* parse error */ }
        } catch { /* curl failed */ }

        res.json({
            enabled: true,
            running: torRunning,
            health,
            tor_ip: torIP,
            exit_node: exitNode,
            socks_proxy: '172.20.0.5:9050',
            dns_port: '172.20.0.5:5353',
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Request new Tor identity (NEWNYM signal)
app.post('/api/tor/newnym', async (req, res) => {
    try {
        const containerName = CONTAINER_PREFIX + 'tor';
        const container = docker.getContainer(containerName);
        
        // Check if running
        const info = await container.inspect();
        if (!info.State.Running) {
            return res.status(400).json({ error: 'Tor container not running' });
        }

        // Send NEWNYM signal via control port
        const execNewnym = await container.exec({
            Cmd: ['sh', '-c', 'echo -e "AUTHENTICATE\\nSIGNAL NEWNYM\\nQUIT" | nc 127.0.0.1 9051'],
            AttachStdout: true,
            AttachStderr: true,
        });
        const stream = await execNewnym.start();
        let output = '';
        await new Promise((resolve) => {
            stream.on('data', chunk => { output += chunk.toString().replace(/^.{8}/gm, ''); });
            stream.on('end', resolve);
            stream.on('error', resolve);
        });

        // Check if NEWNYM was accepted
        const newnymSuccess = output.includes('250 OK');

        // Wait for new circuit
        await new Promise(resolve => setTimeout(resolve, 2000));

        // Get new IP
        let newIP = null;
        try {
            const execCheck = await container.exec({
                Cmd: ['curl', '-s', '--socks5', '127.0.0.1:9050', '--max-time', '15', 'https://check.torproject.org/api/ip'],
                AttachStdout: true,
                AttachStderr: true,
            });
            const checkStream = await execCheck.start();
            let ipOutput = '';
            await new Promise((resolve) => {
                checkStream.on('data', chunk => { ipOutput += chunk.toString().replace(/^.{8}/gm, ''); });
                checkStream.on('end', resolve);
                checkStream.on('error', resolve);
            });
            
            try {
                const ipData = JSON.parse(ipOutput.trim());
                newIP = ipData.IP;
            } catch { /* parse error */ }
        } catch { /* curl failed */ }

        res.json({
            success: newnymSuccess,
            message: newnymSuccess ? 'New Tor identity acquired' : 'NEWNYM sent (may take a moment)',
            new_ip: newIP,
        });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Enable Tor (start container)
app.post('/api/tor/enable', async (req, res) => {
    try {
        const containerName = CONTAINER_PREFIX + 'tor';
        const container = docker.getContainer(containerName);
        
        try {
            const info = await container.inspect();
            if (info.State.Running) {
                return res.json({ success: true, message: 'Tor already running' });
            }
            await container.start();
        } catch {
            // Container doesn't exist - need to create it
            return res.status(400).json({
                error: 'Tor container not found',
                hint: 'Run: docker compose --profile tor up -d'
            });
        }

        res.json({ success: true, message: 'Tor started' });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Disable Tor (stop container)
app.post('/api/tor/disable', async (req, res) => {
    try {
        const containerName = CONTAINER_PREFIX + 'tor';
        const container = docker.getContainer(containerName);
        
        try {
            const info = await container.inspect();
            if (!info.State.Running) {
                return res.json({ success: true, message: 'Tor already stopped' });
            }
            await container.stop();
        } catch {
            return res.json({ success: true, message: 'Tor container not found' });
        }

        res.json({ success: true, message: 'Tor stopped' });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Get Privoxy status (HTTP proxy that routes through Tor)
app.get('/api/proxy/status', async (req, res) => {
    try {
        const containerName = CONTAINER_PREFIX + 'privoxy';
        const container = docker.getContainer(containerName);
        
        try {
            const info = await container.inspect();
            res.json({
                enabled: info.State.Running,
                running: info.State.Running,
                health: info.State.Health ? info.State.Health.Status : 'no-healthcheck',
                http_proxy: '192.168.1.150:8118',
                forwards_to: 'Tor SOCKS5 (172.20.0.5:9050)',
            });
        } catch {
            res.json({
                enabled: false,
                running: false,
                message: 'Privoxy container not found. Start with: docker compose --profile proxy up -d'
            });
        }
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// Mobile Onboarding Flow
app.get('/api/system/onboarding', (req, res) => {
    const onboardedFile = path.join('/opt/privacy-pi', '.onboarded');
    res.json({ is_first_run: !fs.existsSync(onboardedFile) });
});

app.post('/api/system/onboarding/complete', (req, res) => {
    try {
        const onboardedFile = path.join('/opt/privacy-pi', '.onboarded');
        fs.writeFileSync(onboardedFile, new Date().toISOString());
        res.json({ success: true, message: 'Onboarding marked as complete.' });
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// System info
app.get('/api/system', async (req, res) => {
    try {
        const info = {};

        // Host IP
        try {
            const netInterfaces = require('os').networkInterfaces();
            for (const [name, addrs] of Object.entries(netInterfaces)) {
                for (const addr of addrs) {
                    if (addr.family === 'IPv4' && !addr.internal) {
                        info.ip = addr.address;
                        info.interface = name;
                        break;
                    }
                }
                if (info.ip) break;
            }
        } catch { /* ignore */ }

        // Uptime
        info.uptime_seconds = Math.round(process.uptime());

        // Docker info
        try {
            const dockerInfo = await docker.info();
            info.docker = {
                version: dockerInfo.ServerVersion,
                containers_running: dockerInfo.ContainersRunning,
                containers_total: dockerInfo.Containers,
                architecture: dockerInfo.Architecture,
                os: dockerInfo.OperatingSystem,
            };
        } catch { /* ignore */ }

        res.json(info);
    } catch (err) {
        res.status(500).json({ error: err.message });
    }
});

// ── Start server ────────────────────────────────────────────
app.listen(port, '0.0.0.0', () => {
    console.log(`Privacy Pi API listening on http://0.0.0.0:${port}`);
    console.log(`Privacy mode: ${getCurrentMode()}`);
});
