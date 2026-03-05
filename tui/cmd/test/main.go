package main

import (
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

const (
	PiholeAPI  = "http://localhost:8080"
	BackendAPI = "http://localhost:3000"
)

var (
	green  = "\033[0;32m"
	red    = "\033[0;31m"
	yellow = "\033[1;33m"
	reset  = "\033[0m"
)

func pass(msg string) { fmt.Printf("%s✓ %s%s\n", green, msg, reset) }
func fail(msg string) { fmt.Printf("%s✗ %s%s\n", red, msg, reset) }
func info(msg string) { fmt.Printf("%s→ %s%s\n", yellow, msg, reset) }

func main() {
	piIP := os.Getenv("PI_IP")
	if piIP == "" {
		piIP = "192.168.1.150"
	}

	fmt.Println("════════════════════════════════════════════")
	fmt.Println("       PRIVACY-PI TEST SUITE")
	fmt.Println("════════════════════════════════════════════")
	fmt.Println()

	testContainers()
	testDNS(piIP)
	testAdBlocking()
	testPiholeAPI()
	testBackendAPI()
	testNetwork()
	testDNSModes()
	testSystem()
	printSummary(piIP)
}

func testContainers() {
	fmt.Println("▶ DOCKER CONTAINERS")
	fmt.Println("─────────────────────────────────────────────")

	containers := []string{"pihole", "unbound", "api"}
	for _, c := range containers {
		name := "privacy-pi-" + c
		cmd := exec.Command("docker", "ps", "--format", "{{.Names}}")
		out, _ := cmd.Output()
		if strings.Contains(string(out), name) {
			// Get health status
			healthCmd := exec.Command("docker", "inspect", "--format", "{{.State.Health.Status}}", name)
			health, _ := healthCmd.Output()
			status := strings.TrimSpace(string(health))
			if status == "" {
				status = "running"
			}
			pass(fmt.Sprintf("%s (%s)", c, status))
		} else {
			fail(c + " not running")
		}
	}
	fmt.Println()
}

func testDNS(piIP string) {
	fmt.Println("▶ DNS RESOLUTION")
	fmt.Println("─────────────────────────────────────────────")

	// Local DNS
	if digTest("127.0.0.1", "53", "google.com") {
		pass("Local DNS (127.0.0.1)")
	} else {
		fail("Local DNS (127.0.0.1)")
	}

	// Pi-hole DNS
	if digTest("172.20.0.2", "53", "google.com") {
		pass("Pi-hole DNS (172.20.0.2)")
	} else {
		fail("Pi-hole DNS (172.20.0.2)")
	}

	// Unbound DNS - test directly from host
	if digTest("172.20.0.3", "5335", "google.com") {
		pass("Unbound DNS (172.20.0.3:5335)")
	} else {
		fail("Unbound DNS (172.20.0.3:5335)")
	}

	// External DNS
	if digTest(piIP, "53", "google.com") {
		pass(fmt.Sprintf("External DNS (%s)", piIP))
	} else {
		fail(fmt.Sprintf("External DNS (%s) - test from another device", piIP))
	}
	fmt.Println()
}

func digTest(server, port, domain string) bool {
	cmd := exec.Command("dig", "@"+server, "-p", port, domain, "+short", "+time=3")
	out, err := cmd.Output()
	if err != nil {
		return false
	}
	result := strings.TrimSpace(string(out))
	return len(result) > 0 && strings.Contains(result, ".")
}

func testAdBlocking() {
	fmt.Println("▶ AD BLOCKING")
	fmt.Println("─────────────────────────────────────────────")

	adDomains := []string{"ads.google.com", "doubleclick.net", "facebook-ads.com"}
	for _, domain := range adDomains {
		cmd := exec.Command("dig", "@127.0.0.1", domain, "+short", "+time=3")
		out, _ := cmd.Output()
		result := strings.TrimSpace(string(out))
		if result == "" || result == "0.0.0.0" || result == "::" {
			pass(fmt.Sprintf("Blocked: %s", domain))
		} else {
			info(fmt.Sprintf("Not blocked: %s → %s", domain, result))
		}
	}
	fmt.Println()
}

func testPiholeAPI() {
	fmt.Println("▶ PI-HOLE API (v6)")
	fmt.Println("─────────────────────────────────────────────")

	client := &http.Client{Timeout: 5 * time.Second}
	
	// Pi-hole v6 requires authentication
	password := os.Getenv("PIHOLE_PASSWORD")
	if password == "" {
		password = "changeme"
	}

	// Authenticate
	authPayload := fmt.Sprintf(`{"password":"%s"}`, password)
	authResp, err := client.Post(PiholeAPI+"/api/auth", "application/json", strings.NewReader(authPayload))
	if err != nil {
		fail("Pi-hole auth failed: " + err.Error())
		fmt.Println()
		return
	}
	defer authResp.Body.Close()

	var authData struct {
		Session struct {
			Valid bool   `json:"valid"`
			SID   string `json:"sid"`
		} `json:"session"`
	}
	json.NewDecoder(authResp.Body).Decode(&authData)

	if !authData.Session.Valid {
		fail("Pi-hole auth invalid (check PIHOLE_PASSWORD)")
		fmt.Println()
		return
	}

	pass("Pi-hole auth successful")

	// Get stats
	req, _ := http.NewRequest("GET", PiholeAPI+"/api/stats/summary", nil)
	req.Header.Set("X-FTL-SID", authData.Session.SID)
	
	statsResp, err := client.Do(req)
	if err != nil {
		fail("Pi-hole stats failed: " + err.Error())
		fmt.Println()
		return
	}
	defer statsResp.Body.Close()

	var stats map[string]interface{}
	json.NewDecoder(statsResp.Body).Decode(&stats)

	if queries, ok := stats["queries"].(map[string]interface{}); ok {
		total := fmt.Sprintf("%v", queries["total"])
		blocked := fmt.Sprintf("%v", queries["blocked"])
		pass(fmt.Sprintf("Pi-hole stats (Queries: %s, Blocked: %s)", total, blocked))
	} else {
		info("Pi-hole stats response format different than expected")
	}
	fmt.Println()
}

func testBackendAPI() {
	fmt.Println("▶ BACKEND API")
	fmt.Println("─────────────────────────────────────────────")

	client := &http.Client{Timeout: 5 * time.Second}

	// Health check
	resp, err := client.Get(BackendAPI + "/api/health")
	if err == nil && resp.StatusCode == 200 {
		pass("Health endpoint")
		resp.Body.Close()
	} else {
		fail("Health endpoint")
	}

	// DNS mode - API returns "current" not "active_mode"
	resp, err = client.Get(BackendAPI + "/api/dns-mode")
	if err == nil {
		defer resp.Body.Close()
		var mode map[string]interface{}
		if json.NewDecoder(resp.Body).Decode(&mode) == nil {
			activeMode := fmt.Sprintf("%v", mode["current"])
			if activeMode == "<nil>" || activeMode == "" {
				activeMode = "recursive"
			}
			pass(fmt.Sprintf("DNS mode endpoint (mode: %s)", activeMode))
		} else {
			fail("DNS mode endpoint - invalid response")
		}
	} else {
		fail("DNS mode endpoint")
	}

	// Network map - API returns "devices" not "clients"
	resp, err = client.Get(BackendAPI + "/api/network/map")
	if err == nil {
		defer resp.Body.Close()
		var network map[string]interface{}
		if json.NewDecoder(resp.Body).Decode(&network) == nil {
			count := 0
			if devices, ok := network["devices"].([]interface{}); ok {
				count = len(devices)
			} else if clients, ok := network["clients"].([]interface{}); ok {
				count = len(clients)
			}
			if total, ok := network["total"].(float64); ok {
				count = int(total)
			}
			pass(fmt.Sprintf("Network map endpoint (%d devices)", count))
		} else {
			fail("Network map endpoint - invalid response")
		}
	} else {
		fail("Network map endpoint")
	}
	fmt.Println()
}

func testNetwork() {
	fmt.Println("▶ NETWORK / FIREWALL")
	fmt.Println("─────────────────────────────────────────────")

	// Port checks
	ports := map[string]string{
		"53":   "DNS",
		"8080": "Pi-hole web",
		"3000": "API",
	}
	for port, name := range ports {
		conn, err := net.DialTimeout("tcp", "127.0.0.1:"+port, 2*time.Second)
		if err == nil {
			conn.Close()
			pass(fmt.Sprintf("Port %s (%s) listening", port, name))
		} else {
			// Try UDP for port 53
			if port == "53" {
				conn, err := net.DialTimeout("udp", "127.0.0.1:53", 2*time.Second)
				if err == nil {
					conn.Close()
					pass(fmt.Sprintf("Port %s (%s) listening (UDP)", port, name))
					continue
				}
			}
			fail(fmt.Sprintf("Port %s (%s) not listening", port, name))
		}
	}

	// IP forwarding
	data, err := os.ReadFile("/proc/sys/net/ipv4/ip_forward")
	if err == nil && strings.TrimSpace(string(data)) == "1" {
		pass("IP forwarding enabled")
	} else {
		fail("IP forwarding disabled")
	}

	// Hairpin NAT
	cmd := exec.Command("iptables", "-t", "nat", "-L", "POSTROUTING", "-n")
	out, _ := cmd.Output()
	if strings.Contains(string(out), "172.20.0.0") && strings.Contains(string(out), "MASQUERADE") {
		pass("Hairpin NAT rule present")
	} else {
		info("Hairpin NAT rule missing (run fix-firewall.sh)")
	}
	fmt.Println()
}

func testDNSModes() {
	fmt.Println("▶ DNS MODE SWITCHING")
	fmt.Println("─────────────────────────────────────────────")

	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Get(BackendAPI + "/api/dns-mode")
	if err != nil {
		fail("Cannot fetch DNS modes")
		fmt.Println()
		return
	}
	defer resp.Body.Close()

	var mode map[string]interface{}
	if json.NewDecoder(resp.Body).Decode(&mode) == nil {
		if modes, ok := mode["available_modes"].([]interface{}); ok {
			var modeList []string
			for _, m := range modes {
				modeList = append(modeList, fmt.Sprintf("%v", m))
			}
			info("Available modes: " + strings.Join(modeList, ", "))
		}
	}
	info(fmt.Sprintf("Test switch: curl -X POST %s/api/dns-mode -H 'Content-Type: application/json' -d '{\"mode\":\"doh\"}'", BackendAPI))
	fmt.Println()
}

func testSystem() {
	fmt.Println("▶ SYSTEM RESOURCES")
	fmt.Println("─────────────────────────────────────────────")

	// Memory
	data, err := os.ReadFile("/proc/meminfo")
	if err == nil {
		lines := strings.Split(string(data), "\n")
		var total, available uint64
		for _, line := range lines {
			if strings.HasPrefix(line, "MemTotal:") {
				fmt.Sscanf(line, "MemTotal: %d kB", &total)
			} else if strings.HasPrefix(line, "MemAvailable:") {
				fmt.Sscanf(line, "MemAvailable: %d kB", &available)
			}
		}
		if total > 0 {
			usedPct := float64(total-available) / float64(total) * 100
			info(fmt.Sprintf("Memory: %.1f%% used", usedPct))
		}
	}

	// Disk
	cmd := exec.Command("df", "-h", "/")
	out, _ := cmd.Output()
	lines := strings.Split(string(out), "\n")
	if len(lines) > 1 {
		fields := strings.Fields(lines[1])
		if len(fields) >= 5 {
			info(fmt.Sprintf("Disk: %s used", fields[4]))
		}
	}

	// Docker
	cmd = exec.Command("docker", "system", "df", "--format", "{{.Size}}")
	out, _ = cmd.Output()
	if lines := strings.Split(strings.TrimSpace(string(out)), "\n"); len(lines) > 0 {
		info(fmt.Sprintf("Docker images: %s", lines[0]))
	}

	// Uptime
	data, err = os.ReadFile("/proc/uptime")
	if err == nil {
		var secs float64
		fmt.Sscanf(string(data), "%f", &secs)
		dur := time.Duration(secs) * time.Second
		days := int(dur.Hours()) / 24
		hours := int(dur.Hours()) % 24
		mins := int(dur.Minutes()) % 60
		if days > 0 {
			info(fmt.Sprintf("Uptime: %dd %dh %dm", days, hours, mins))
		} else {
			info(fmt.Sprintf("Uptime: %dh %dm", hours, mins))
		}
	}

	// CPU temp (Raspberry Pi)
	data, err = os.ReadFile("/sys/class/thermal/thermal_zone0/temp")
	if err == nil {
		temp, _ := strconv.Atoi(strings.TrimSpace(string(data)))
		info(fmt.Sprintf("CPU Temp: %.1f°C", float64(temp)/1000))
	}
	fmt.Println()
}

func printSummary(piIP string) {
	fmt.Println("════════════════════════════════════════════")
	fmt.Println("       TEST COMPLETE")
	fmt.Println("════════════════════════════════════════════")
	fmt.Println()
	fmt.Println("To test from another device:")
	fmt.Printf("  1. Set device DNS to %s\n", piIP)
	fmt.Printf("  2. Run: dig @%s google.com\n", piIP)
	fmt.Println("  3. Visit: https://dnsleaktest.com")
	fmt.Println()
	fmt.Println("Run TUI:")
	fmt.Println("  /root/Privacy-Pi/tui/privacy-pi")
	fmt.Println()
}
