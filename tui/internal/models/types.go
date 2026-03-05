package models

type PiholeStats struct {
	DomainsBlocked   int     `json:"domains_being_blocked"`
	DNSQueriesToday  int     `json:"dns_queries_today"`
	AdsBlockedToday  int     `json:"ads_blocked_today"`
	AdsPercentage    float64 `json:"ads_percentage_today"`
	UniqueDomains    int     `json:"unique_domains"`
	QueriesForwarded int     `json:"queries_forwarded"`
	QueriesCached    int     `json:"queries_cached"`
	ClientsEverSeen  int     `json:"clients_ever_seen"`
	UniqueClients    int     `json:"unique_clients"`
	Status           string  `json:"status"`
}

type NetworkClient struct {
	IP       string `json:"ip"`
	MAC      string `json:"mac"`
	Hostname string `json:"hostname"`
	Source   string `json:"source"`
}

type DNSMode struct {
	ActiveMode string   `json:"active_mode"`
	Available  []string `json:"available_modes"`
}

type PrivacyMode struct {
	Name        string   `json:"name"`
	Description string   `json:"description"`
	DNSMode     string   `json:"dns_mode"`
	Features    []string `json:"features"`
}

type SystemStats struct {
	CPUUsage    float64 `json:"cpu_usage"`
	MemoryUsage float64 `json:"memory_usage"`
	DiskUsage   float64 `json:"disk_usage"`
	Uptime      string  `json:"uptime"`
}

type TorStatus struct {
	Enabled    bool   `json:"enabled"`
	Running    bool   `json:"running"`
	Health     string `json:"health"`
	TorIP      string `json:"tor_ip"`
	ExitNode   string `json:"exit_node"`
	SocksProxy string `json:"socks_proxy"`
	DNSPort    string `json:"dns_port"`
	Message    string `json:"message"`
}

type ProxyStatus struct {
	Enabled    bool   `json:"enabled"`
	Running    bool   `json:"running"`
	Health     string `json:"health"`
	HTTPProxy  string `json:"http_proxy"`
	ForwardsTo string `json:"forwards_to"`
	Message    string `json:"message"`
}

type WireGuardPeer struct {
	PublicKey       string `json:"public_key"`
	Endpoint        string `json:"endpoint"`
	AllowedIPs      string `json:"allowed_ips"`
	LatestHandshake string `json:"latest_handshake"`
	Transfer        string `json:"transfer"`
}

type WireGuardStatus struct {
	Running bool            `json:"running"`
	Health  string          `json:"health"`
	Peers   []WireGuardPeer `json:"peers"`
	Message string          `json:"message"`
}

type WireGuardQR struct {
	Peer   int    `json:"peer"`
	Config string `json:"config"`
	QR     string `json:"qr"`
	Error  string `json:"error"`
}
