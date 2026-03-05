package api

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"runtime"
	"strconv"
	"strings"
	"time"

	"github.com/privacy-pi/tui/internal/models"
)

const (
	PiholeURL  = "http://localhost:8080"
	BackendAPI = "http://localhost:3000"
)

type Client struct {
	httpClient   *http.Client
	piholeSID    string
	piholeCSRF   string
	sidExpiry    time.Time
}

func NewClient() *Client {
	return &Client{
		httpClient: &http.Client{Timeout: 5 * time.Second},
	}
}

// Pi-hole v6 authentication
func (c *Client) authenticatePihole() error {
	// Check if we have a valid session
	if c.piholeSID != "" && time.Now().Before(c.sidExpiry) {
		return nil
	}

	// Get password from environment or use default
	password := os.Getenv("PIHOLE_PASSWORD")
	if password == "" {
		password = "changeme"
	}

	payload := map[string]string{"password": password}
	body, _ := json.Marshal(payload)

	resp, err := c.httpClient.Post(PiholeURL+"/api/auth", "application/json", bytes.NewReader(body))
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	var authResp struct {
		Session struct {
			Valid    bool   `json:"valid"`
			SID      string `json:"sid"`
			CSRF     string `json:"csrf"`
			Validity int    `json:"validity"`
		} `json:"session"`
	}

	if err := json.NewDecoder(resp.Body).Decode(&authResp); err != nil {
		return err
	}

	if !authResp.Session.Valid {
		return fmt.Errorf("pi-hole authentication failed")
	}

	c.piholeSID = authResp.Session.SID
	c.piholeCSRF = authResp.Session.CSRF
	c.sidExpiry = time.Now().Add(time.Duration(authResp.Session.Validity-30) * time.Second)

	return nil
}

func (c *Client) GetPiholeStats() (*models.PiholeStats, error) {
	// Try Pi-hole v6 API first
	if err := c.authenticatePihole(); err == nil {
		req, _ := http.NewRequest("GET", PiholeURL+"/api/stats/summary", nil)
		req.Header.Set("X-FTL-SID", c.piholeSID)

		resp, err := c.httpClient.Do(req)
		if err == nil && resp.StatusCode == 200 {
			defer resp.Body.Close()
			var v6Stats struct {
				Queries struct {
					Total   int `json:"total"`
					Blocked int `json:"blocked"`
					Percent float64 `json:"percent_blocked"`
				} `json:"queries"`
				Gravity struct {
					DomainsBlocked int `json:"domains_being_blocked"`
				} `json:"gravity"`
				Clients struct {
					Total  int `json:"total"`
					Active int `json:"active"`
				} `json:"clients"`
			}
			if json.NewDecoder(resp.Body).Decode(&v6Stats) == nil {
				return &models.PiholeStats{
					DNSQueriesToday:  v6Stats.Queries.Total,
					AdsBlockedToday:  v6Stats.Queries.Blocked,
					AdsPercentage:    v6Stats.Queries.Percent,
					DomainsBlocked:   v6Stats.Gravity.DomainsBlocked,
					UniqueClients:    v6Stats.Clients.Active,
					ClientsEverSeen:  v6Stats.Clients.Total,
					Status:           "enabled",
				}, nil
			}
		}
	}

	// Fallback: try to get stats via pihole CLI in container
	cmd := exec.Command("docker", "exec", "privacy-pi-pihole", "pihole", "-c", "-j")
	out, err := cmd.Output()
	if err == nil {
		var cliStats struct {
			DNSQueries  string `json:"dns_queries_today"`
			AdsBlocked  string `json:"ads_blocked_today"`
			AdsPercent  string `json:"ads_percentage_today"`
			Domains     string `json:"domains_being_blocked"`
		}
		if json.Unmarshal(out, &cliStats) == nil {
			queries, _ := strconv.Atoi(cliStats.DNSQueries)
			blocked, _ := strconv.Atoi(cliStats.AdsBlocked)
			percent, _ := strconv.ParseFloat(cliStats.AdsPercent, 64)
			domains, _ := strconv.Atoi(cliStats.Domains)
			return &models.PiholeStats{
				DNSQueriesToday:  queries,
				AdsBlockedToday:  blocked,
				AdsPercentage:    percent,
				DomainsBlocked:   domains,
				Status:           "enabled",
			}, nil
		}
	}

	// Final fallback: get basic stats from FTL database
	cmd = exec.Command("docker", "exec", "privacy-pi-pihole", "sh", "-c", 
		"pihole-FTL sqlite3 /etc/pihole/pihole-FTL.db 'SELECT COUNT(*) FROM queries WHERE timestamp > strftime(\"%s\",\"now\",\"-1 day\")'")
	out, err = cmd.Output()
	if err == nil {
		queries, _ := strconv.Atoi(strings.TrimSpace(string(out)))
		return &models.PiholeStats{
			DNSQueriesToday: queries,
			Status:          "enabled",
		}, nil
	}

	return nil, fmt.Errorf("could not get pi-hole stats")
}

func (c *Client) GetNetworkClients() ([]models.NetworkClient, error) {
	resp, err := c.httpClient.Get(BackendAPI + "/api/network/map")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	// API returns "devices" not "clients"
	var result struct {
		Devices []models.NetworkClient `json:"devices"`
		Clients []models.NetworkClient `json:"clients"`
		Total   int                    `json:"total"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&result); err != nil {
		return nil, err
	}
	
	// Try devices first, fall back to clients
	if len(result.Devices) > 0 {
		return result.Devices, nil
	}
	return result.Clients, nil
}

func (c *Client) GetDNSMode() (*models.DNSMode, error) {
	resp, err := c.httpClient.Get(BackendAPI + "/api/dns-mode")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	// API returns "current" not "active_mode"
	var result struct {
		Current     string                 `json:"current"`
		ActiveMode  string                 `json:"active_mode"`
		Available   map[string]interface{} `json:"available"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&result); err != nil {
		return nil, err
	}

	mode := &models.DNSMode{}
	if result.Current != "" {
		mode.ActiveMode = result.Current
	} else if result.ActiveMode != "" {
		mode.ActiveMode = result.ActiveMode
	} else {
		mode.ActiveMode = "recursive"
	}

	// Extract available mode names
	for name := range result.Available {
		mode.Available = append(mode.Available, name)
	}

	return mode, nil
}

func (c *Client) SetDNSMode(mode string) error {
	// API expects POST with JSON body, not URL path
	payload := map[string]string{"mode": mode}
	body, _ := json.Marshal(payload)
	
	resp, err := c.httpClient.Post(BackendAPI+"/api/dns-mode", "application/json", bytes.NewReader(body))
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("failed to set DNS mode: %s", resp.Status)
	}
	return nil
}

func (c *Client) GetSystemStats() (*models.SystemStats, error) {
	stats := &models.SystemStats{}

	// CPU usage
	if runtime.GOOS == "linux" {
		cmd := exec.Command("sh", "-c", "top -bn1 | grep 'Cpu(s)' | awk '{print $2}'")
		out, err := cmd.Output()
		if err == nil {
			cpu, _ := strconv.ParseFloat(strings.TrimSpace(string(out)), 64)
			stats.CPUUsage = cpu
		}
	}

	// Memory usage
	if f, err := os.Open("/proc/meminfo"); err == nil {
		defer f.Close()
		scanner := bufio.NewScanner(f)
		var total, available uint64
		for scanner.Scan() {
			line := scanner.Text()
			if strings.HasPrefix(line, "MemTotal:") {
				fmt.Sscanf(line, "MemTotal: %d kB", &total)
			} else if strings.HasPrefix(line, "MemAvailable:") {
				fmt.Sscanf(line, "MemAvailable: %d kB", &available)
			}
		}
		if total > 0 {
			stats.MemoryUsage = float64(total-available) / float64(total) * 100
		}
	}

	// Uptime
	if data, err := os.ReadFile("/proc/uptime"); err == nil {
		var upSecs float64
		fmt.Sscanf(string(data), "%f", &upSecs)
		dur := time.Duration(upSecs) * time.Second
		days := int(dur.Hours()) / 24
		hours := int(dur.Hours()) % 24
		mins := int(dur.Minutes()) % 60
		if days > 0 {
			stats.Uptime = fmt.Sprintf("%dd %dh %dm", days, hours, mins)
		} else {
			stats.Uptime = fmt.Sprintf("%dh %dm", hours, mins)
		}
	}

	return stats, nil
}

func (c *Client) GetContainerStatus() (map[string]string, error) {
	cmd := exec.Command("docker", "ps", "--format", "{{.Names}}:{{.Status}}")
	out, err := cmd.Output()
	if err != nil {
		return nil, err
	}

	status := make(map[string]string)
	for _, line := range strings.Split(strings.TrimSpace(string(out)), "\n") {
		parts := strings.SplitN(line, ":", 2)
		if len(parts) == 2 {
			name := strings.TrimPrefix(parts[0], "privacy-pi-")
			status[name] = parts[1]
		}
	}
	return status, nil
}

// Tor control functions
func (c *Client) GetTorStatus() (*models.TorStatus, error) {
	resp, err := c.httpClient.Get(BackendAPI + "/api/tor/status")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	var result models.TorStatus
	json.NewDecoder(resp.Body).Decode(&result)
	return &result, nil
}

func (c *Client) NewTorIdentity() (*models.TorStatus, error) {
	resp, err := c.httpClient.Post(BackendAPI+"/api/tor/newnym", "application/json", nil)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	var result struct {
		Success bool   `json:"success"`
		NewIP   string `json:"new_ip"`
		Message string `json:"message"`
	}
	json.NewDecoder(resp.Body).Decode(&result)

	return &models.TorStatus{
		Running: true,
		TorIP:   result.NewIP,
		Message: result.Message,
	}, nil
}

func (c *Client) GetProxyStatus() (*models.ProxyStatus, error) {
	resp, err := c.httpClient.Get(BackendAPI + "/api/proxy/status")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	var result models.ProxyStatus
	json.NewDecoder(resp.Body).Decode(&result)
	return &result, nil
}

// WireGuard control functions
func (c *Client) GetWireGuardStatus() (*models.WireGuardStatus, error) {
	// First check container status
	cmd := exec.Command("docker", "inspect", "-f", "{{.State.Running}}", "privacy-pi-wireguard")
	out, err := cmd.Output()
	if err != nil {
		return &models.WireGuardStatus{
			Running: false,
			Message: "WireGuard container not found. Start with: docker compose --profile vpn up -d",
		}, nil
	}

	running := strings.TrimSpace(string(out)) == "true"
	status := &models.WireGuardStatus{Running: running}

	if !running {
		status.Message = "WireGuard container exists but not running"
		return status, nil
	}

	// Get peer list from API
	resp, err := c.httpClient.Get(BackendAPI + "/api/wireguard/peers")
	if err != nil {
		status.Message = "Could not fetch peers: " + err.Error()
		return status, nil
	}
	defer resp.Body.Close()

	var peersResp struct {
		Peers []models.WireGuardPeer `json:"peers"`
		Error string                 `json:"error"`
	}
	json.NewDecoder(resp.Body).Decode(&peersResp)
	status.Peers = peersResp.Peers
	if peersResp.Error != "" {
		status.Message = peersResp.Error
	}

	return status, nil
}

func (c *Client) GetWireGuardQR(peerNum int) (*models.WireGuardQR, error) {
	resp, err := c.httpClient.Get(fmt.Sprintf("%s/api/wireguard/qr/%d", BackendAPI, peerNum))
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	var result models.WireGuardQR
	json.NewDecoder(resp.Body).Decode(&result)
	return &result, nil
}

func (c *Client) GetWireGuardPeerCount() int {
	// Check how many peer configs exist
	cmd := exec.Command("docker", "exec", "privacy-pi-wireguard", "sh", "-c", "ls -d /config/peer* 2>/dev/null | wc -l")
	out, err := cmd.Output()
	if err != nil {
		return 3 // default
	}
	count, _ := strconv.Atoi(strings.TrimSpace(string(out)))
	if count == 0 {
		return 3
	}
	return count
}
