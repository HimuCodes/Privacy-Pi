package ui

import (
	"fmt"
	"strings"
	"time"

	"github.com/privacy-pi/tui/internal/api"
	"github.com/privacy-pi/tui/internal/models"

	"charm.land/bubbles/v2/key"
	"charm.land/bubbles/v2/spinner"
	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

// Styles
var (
	primaryColor   = lipgloss.Color("#ff5500")
	secondaryColor = lipgloss.Color("#00ff88")
	dimColor       = lipgloss.Color("#666666")
	errorColor     = lipgloss.Color("#ff4444")
	whiteColor     = lipgloss.Color("#ffffff")

	titleStyle = lipgloss.NewStyle().
			Bold(true).
			Foreground(primaryColor).
			MarginBottom(1)

	boxStyle = lipgloss.NewStyle().
			Border(lipgloss.RoundedBorder()).
			BorderForeground(dimColor).
			Padding(1, 2)

	statLabelStyle = lipgloss.NewStyle().
			Foreground(dimColor)

	statValueStyle = lipgloss.NewStyle().
			Bold(true).
			Foreground(whiteColor)

	successStyle = lipgloss.NewStyle().
			Foreground(secondaryColor)

	errorStyle = lipgloss.NewStyle().
			Foreground(errorColor)

	helpStyle = lipgloss.NewStyle().
			Foreground(dimColor).
			MarginTop(1)

	selectedStyle = lipgloss.NewStyle().
			Bold(true).
			Foreground(primaryColor)

	tabStyle = lipgloss.NewStyle().
			Padding(0, 2).
			Foreground(dimColor)

	activeTabStyle = lipgloss.NewStyle().
			Padding(0, 2).
			Bold(true).
			Foreground(primaryColor).
			Underline(true)

	dimStyle = lipgloss.NewStyle().
			Foreground(dimColor)
)

// Tab enum
type tab int

const (
	tabDashboard tab = iota
	tabNetwork
	tabDNS
	tabTor
	tabWireGuard
	tabContainers
)

// Messages
type tickMsg time.Time
type statsMsg struct {
	pihole     *models.PiholeStats
	system     *models.SystemStats
	containers map[string]string
	err        error
}
type clientsMsg struct {
	clients []models.NetworkClient
	err     error
}
type dnsModeMsg struct {
	mode *models.DNSMode
	err  error
}
type torStatusMsg struct {
	tor   *models.TorStatus
	proxy *models.ProxyStatus
	err   error
}
type torNewIdentityMsg struct {
	tor *models.TorStatus
	err error
}
type wgStatusMsg struct {
	status *models.WireGuardStatus
	err    error
}
type wgQRMsg struct {
	qr  *models.WireGuardQR
	err error
}

// Key bindings
type keyMap struct {
	Tab      key.Binding
	ShiftTab key.Binding
	Up       key.Binding
	Down     key.Binding
	Enter    key.Binding
	Refresh  key.Binding
	NewID    key.Binding
	Quit     key.Binding
}

var keys = keyMap{
	Tab:      key.NewBinding(key.WithKeys("tab"), key.WithHelp("tab", "next tab")),
	ShiftTab: key.NewBinding(key.WithKeys("shift+tab"), key.WithHelp("shift+tab", "prev tab")),
	Up:       key.NewBinding(key.WithKeys("up", "k"), key.WithHelp("↑/k", "up")),
	Down:     key.NewBinding(key.WithKeys("down", "j"), key.WithHelp("↓/j", "down")),
	Enter:    key.NewBinding(key.WithKeys("enter"), key.WithHelp("enter", "select")),
	Refresh:  key.NewBinding(key.WithKeys("r"), key.WithHelp("r", "refresh")),
	NewID:    key.NewBinding(key.WithKeys("n"), key.WithHelp("n", "new identity")),
	Quit:     key.NewBinding(key.WithKeys("q", "ctrl+c"), key.WithHelp("q", "quit")),
}

// Model
type Model struct {
	activeTab    tab
	width        int
	height       int
	spinner      spinner.Model
	loading      bool
	lastError    string

	// Data
	piholeStats  *models.PiholeStats
	systemStats  *models.SystemStats
	containers   map[string]string
	clients      []models.NetworkClient
	dnsMode      *models.DNSMode
	torStatus    *models.TorStatus
	proxyStatus  *models.ProxyStatus
	wgStatus     *models.WireGuardStatus
	wgQR         *models.WireGuardQR
	wgPeerCount  int
	wgSelectedPeer int

	// UI state
	selectedDNS  int
	selectedItem int

	// API client
	api *api.Client
}

func NewModel() Model {
	s := spinner.New()
	s.Spinner = spinner.Dot
	s.Style = lipgloss.NewStyle().Foreground(primaryColor)

	return Model{
		activeTab:      tabDashboard,
		spinner:        s,
		loading:        true,
		api:            api.NewClient(),
		containers:     make(map[string]string),
		wgPeerCount:    3,
		wgSelectedPeer: 1,
	}
}

func (m Model) Init() tea.Cmd {
	return tea.Batch(
		m.spinner.Tick,
		m.fetchStats(),
		m.fetchClients(),
		m.fetchDNSMode(),
		m.fetchTorStatus(),
		m.fetchWGStatus(),
		tickCmd(),
	)
}

func tickCmd() tea.Cmd {
	return tea.Tick(5*time.Second, func(t time.Time) tea.Msg {
		return tickMsg(t)
	})
}

func (m Model) fetchStats() tea.Cmd {
	return func() tea.Msg {
		pihole, pErr := m.api.GetPiholeStats()
		system, _ := m.api.GetSystemStats()
		containers, _ := m.api.GetContainerStatus()
		return statsMsg{pihole: pihole, system: system, containers: containers, err: pErr}
	}
}

func (m Model) fetchClients() tea.Cmd {
	return func() tea.Msg {
		clients, err := m.api.GetNetworkClients()
		return clientsMsg{clients: clients, err: err}
	}
}

func (m Model) fetchDNSMode() tea.Cmd {
	return func() tea.Msg {
		mode, err := m.api.GetDNSMode()
		return dnsModeMsg{mode: mode, err: err}
	}
}

func (m Model) fetchTorStatus() tea.Cmd {
	return func() tea.Msg {
		tor, err := m.api.GetTorStatus()
		proxy, _ := m.api.GetProxyStatus()
		return torStatusMsg{tor: tor, proxy: proxy, err: err}
	}
}

func (m Model) requestNewIdentity() tea.Cmd {
	return func() tea.Msg {
		tor, err := m.api.NewTorIdentity()
		return torNewIdentityMsg{tor: tor, err: err}
	}
}

func (m Model) fetchWGStatus() tea.Cmd {
	return func() tea.Msg {
		status, err := m.api.GetWireGuardStatus()
		return wgStatusMsg{status: status, err: err}
	}
}

func (m Model) fetchWGQR(peerNum int) tea.Cmd {
	return func() tea.Msg {
		qr, err := m.api.GetWireGuardQR(peerNum)
		return wgQRMsg{qr: qr, err: err}
	}
}

func (m Model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.KeyMsg:
		switch {
		case key.Matches(msg, keys.Quit):
			return m, tea.Quit

		case key.Matches(msg, keys.Tab):
			m.activeTab = (m.activeTab + 1) % 6
			m.selectedItem = 0

		case key.Matches(msg, keys.ShiftTab):
			m.activeTab = (m.activeTab + 5) % 6
			m.selectedItem = 0

		case key.Matches(msg, keys.Up):
			if m.activeTab == tabWireGuard {
				if m.wgSelectedPeer > 1 {
					m.wgSelectedPeer--
					m.wgQR = nil
				}
			} else if m.selectedItem > 0 {
				m.selectedItem--
			}

		case key.Matches(msg, keys.Down):
			if m.activeTab == tabWireGuard {
				if m.wgSelectedPeer < m.wgPeerCount {
					m.wgSelectedPeer++
					m.wgQR = nil
				}
			} else {
				m.selectedItem++
			}

		case key.Matches(msg, keys.Refresh):
			m.loading = true
			return m, tea.Batch(m.fetchStats(), m.fetchClients(), m.fetchDNSMode(), m.fetchTorStatus(), m.fetchWGStatus())

		case key.Matches(msg, keys.NewID):
			if m.activeTab == tabTor && m.torStatus != nil && m.torStatus.Running {
				m.loading = true
				return m, m.requestNewIdentity()
			}

		case key.Matches(msg, keys.Enter):
			if m.activeTab == tabDNS && m.dnsMode != nil {
				if m.selectedItem < len(m.dnsMode.Available) {
					mode := m.dnsMode.Available[m.selectedItem]
					m.api.SetDNSMode(mode)
					return m, m.fetchDNSMode()
				}
			}
			if m.activeTab == tabWireGuard && m.wgStatus != nil && m.wgStatus.Running {
				m.loading = true
				return m, m.fetchWGQR(m.wgSelectedPeer)
			}
		}

	case tea.WindowSizeMsg:
		m.width = msg.Width
		m.height = msg.Height

	case tickMsg:
		return m, tea.Batch(m.fetchStats(), m.fetchClients(), m.fetchTorStatus(), tickCmd())

	case statsMsg:
		m.loading = false
		if msg.err != nil {
			m.lastError = msg.err.Error()
		} else {
			m.lastError = ""
			m.piholeStats = msg.pihole
		}
		m.systemStats = msg.system
		m.containers = msg.containers

	case clientsMsg:
		if msg.err == nil {
			m.clients = msg.clients
		}

	case dnsModeMsg:
		if msg.err == nil {
			m.dnsMode = msg.mode
		}

	case torStatusMsg:
		if msg.err == nil {
			m.torStatus = msg.tor
		}
		if msg.proxy != nil {
			m.proxyStatus = msg.proxy
		}

	case torNewIdentityMsg:
		m.loading = false
		if msg.err == nil && msg.tor != nil {
			m.torStatus.TorIP = msg.tor.TorIP
			m.lastError = ""
		} else if msg.err != nil {
			m.lastError = msg.err.Error()
		}

	case wgStatusMsg:
		if msg.err == nil {
			m.wgStatus = msg.status
			if m.wgStatus != nil {
				m.wgPeerCount = m.api.GetWireGuardPeerCount()
			}
		}

	case wgQRMsg:
		m.loading = false
		if msg.err == nil {
			m.wgQR = msg.qr
			m.lastError = ""
		} else {
			m.lastError = msg.err.Error()
		}

	case spinner.TickMsg:
		var cmd tea.Cmd
		m.spinner, cmd = m.spinner.Update(msg)
		return m, cmd
	}

	return m, nil
}

func (m Model) View() tea.View {
	if m.width == 0 {
		return tea.View{Content: "Loading..."}
	}

	var b strings.Builder

	// Header
	header := titleStyle.Render("🛡️  PRIVACY-PI")
	b.WriteString(header)
	b.WriteString("\n\n")

	// Tabs
	tabs := []string{"Dashboard", "Network", "DNS", "Tor", "WireGuard", "Containers"}
	var tabRow strings.Builder
	for i, t := range tabs {
		if tab(i) == m.activeTab {
			tabRow.WriteString(activeTabStyle.Render(t))
		} else {
			tabRow.WriteString(tabStyle.Render(t))
		}
		tabRow.WriteString(" ")
	}
	b.WriteString(tabRow.String())
	b.WriteString("\n\n")

	// Content based on active tab
	switch m.activeTab {
	case tabDashboard:
		b.WriteString(m.renderDashboard())
	case tabNetwork:
		b.WriteString(m.renderNetwork())
	case tabDNS:
		b.WriteString(m.renderDNS())
	case tabTor:
		b.WriteString(m.renderTor())
	case tabWireGuard:
		b.WriteString(m.renderWireGuard())
	case tabContainers:
		b.WriteString(m.renderContainers())
	}

	// Error display
	if m.lastError != "" {
		b.WriteString("\n")
		b.WriteString(errorStyle.Render("⚠ " + m.lastError))
	}

	// Help
	b.WriteString("\n")
	b.WriteString(helpStyle.Render("tab: switch • r: refresh • q: quit"))

	return tea.View{Content: b.String()}
}

func (m Model) renderDashboard() string {
	var b strings.Builder

	// System stats
	sysBox := m.renderSystemStats()
	piholeBox := m.renderPiholeStats()

	// Layout side by side if wide enough
	if m.width > 80 {
		b.WriteString(lipgloss.JoinHorizontal(lipgloss.Top, sysBox, "  ", piholeBox))
	} else {
		b.WriteString(sysBox)
		b.WriteString("\n")
		b.WriteString(piholeBox)
	}

	return b.String()
}

func (m Model) renderSystemStats() string {
	var content strings.Builder
	content.WriteString(statLabelStyle.Render("SYSTEM") + "\n\n")

	if m.systemStats != nil {
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("CPU:"),
			statValueStyle.Render(fmt.Sprintf("%.1f%%", m.systemStats.CPUUsage))))
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("Memory:"),
			statValueStyle.Render(fmt.Sprintf("%.1f%%", m.systemStats.MemoryUsage))))
		content.WriteString(fmt.Sprintf("%s %s",
			statLabelStyle.Render("Uptime:"),
			statValueStyle.Render(m.systemStats.Uptime)))
	} else {
		content.WriteString(dimStyle.Render("Loading..."))
	}

	return boxStyle.Width(30).Render(content.String())
}

func (m Model) renderPiholeStats() string {
	var content strings.Builder
	content.WriteString(statLabelStyle.Render("PI-HOLE") + "\n\n")

	if m.piholeStats != nil {
		status := successStyle.Render("● enabled")
		if m.piholeStats.Status != "enabled" {
			status = errorStyle.Render("● disabled")
		}
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("Status:"),
			status))
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("Queries Today:"),
			statValueStyle.Render(fmt.Sprintf("%d", m.piholeStats.DNSQueriesToday))))
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("Blocked:"),
			statValueStyle.Render(fmt.Sprintf("%d (%.1f%%)", m.piholeStats.AdsBlockedToday, m.piholeStats.AdsPercentage))))
		content.WriteString(fmt.Sprintf("%s %s",
			statLabelStyle.Render("Blocklist:"),
			statValueStyle.Render(fmt.Sprintf("%d domains", m.piholeStats.DomainsBlocked))))
	} else if m.loading {
		content.WriteString(m.spinner.View() + " Loading...")
	} else {
		content.WriteString(errorStyle.Render("Not available"))
	}

	return boxStyle.Width(40).Render(content.String())
}

func (m Model) renderNetwork() string {
	var content strings.Builder
	content.WriteString(statLabelStyle.Render("NETWORK DEVICES") + "\n\n")

	if len(m.clients) == 0 {
		content.WriteString(dimStyle.Render("No devices discovered\n"))
		content.WriteString(dimStyle.Render("Devices will appear when they use Pi as DNS"))
	} else {
		for i, c := range m.clients {
			if i >= 15 {
				content.WriteString(fmt.Sprintf("\n... and %d more", len(m.clients)-15))
				break
			}
			hostname := c.Hostname
			if hostname == "" || hostname == "?" {
				hostname = "Unknown"
			}
			line := fmt.Sprintf("%-15s  %-17s  %s", c.IP, c.MAC, hostname)
			if i == m.selectedItem {
				content.WriteString(selectedStyle.Render("▶ " + line))
			} else {
				content.WriteString("  " + line)
			}
			content.WriteString("\n")
		}
	}

	width := m.width - 4
	if width < 60 {
		width = 60
	}
	return boxStyle.Width(width).Render(content.String())
}

func (m Model) renderDNS() string {
	var content strings.Builder
	content.WriteString(statLabelStyle.Render("DNS ROUTING MODE") + "\n\n")

	if m.dnsMode != nil {
		content.WriteString(fmt.Sprintf("Current: %s\n\n",
			successStyle.Render(strings.ToUpper(m.dnsMode.ActiveMode))))

		for i, mode := range m.dnsMode.Available {
			prefix := "  "
			style := lipgloss.NewStyle()
			if mode == m.dnsMode.ActiveMode {
				prefix = "● "
				style = successStyle
			}
			if i == m.selectedItem {
				content.WriteString(selectedStyle.Render(fmt.Sprintf("▶ %s%s", prefix, strings.ToUpper(mode))))
			} else {
				content.WriteString(style.Render(fmt.Sprintf("  %s%s", prefix, strings.ToUpper(mode))))
			}
			content.WriteString("\n")
		}
		content.WriteString("\n" + helpStyle.Render("Press Enter to switch mode"))
	} else {
		content.WriteString(errorStyle.Render("DNS mode not available"))
	}

	return boxStyle.Width(50).Render(content.String())
}

func (m Model) renderTor() string {
	var content strings.Builder
	content.WriteString(statLabelStyle.Render("TOR ANONYMITY NETWORK") + "\n\n")

	if m.torStatus == nil {
		content.WriteString(dimStyle.Render("Loading Tor status..."))
		return boxStyle.Width(60).Render(content.String())
	}

	if !m.torStatus.Running {
		content.WriteString(errorStyle.Render("● Tor not running\n\n"))
		if m.torStatus.Message != "" {
			content.WriteString(dimStyle.Render(m.torStatus.Message))
		} else {
			content.WriteString(dimStyle.Render("Start Tor with: docker compose --profile tor up -d"))
		}
	} else {
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("Status:"),
			successStyle.Render("● Connected")))
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("Exit IP:"),
			statValueStyle.Render(m.torStatus.TorIP)))
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("SOCKS Proxy:"),
			statValueStyle.Render(m.torStatus.SocksProxy)))
		content.WriteString(fmt.Sprintf("%s %s\n",
			statLabelStyle.Render("DNS Port:"),
			statValueStyle.Render(m.torStatus.DNSPort)))

		content.WriteString("\n")

		// Proxy status
		if m.proxyStatus != nil && m.proxyStatus.Running {
			content.WriteString(fmt.Sprintf("%s %s\n",
				statLabelStyle.Render("HTTP Proxy:"),
				successStyle.Render(m.proxyStatus.HTTPProxy)))
		} else {
			content.WriteString(fmt.Sprintf("%s %s\n",
				statLabelStyle.Render("HTTP Proxy:"),
				dimStyle.Render("not running")))
		}

		content.WriteString("\n" + helpStyle.Render("Press 'n' for new identity"))
	}

	return boxStyle.Width(60).Render(content.String())
}

func (m Model) renderContainers() string {
	var content strings.Builder
	content.WriteString(statLabelStyle.Render("CONTAINERS") + "\n\n")

	if len(m.containers) == 0 {
		content.WriteString(dimStyle.Render("No containers found"))
	} else {
		for name, status := range m.containers {
			statusStyle := successStyle
			statusIcon := "●"
			if !strings.Contains(strings.ToLower(status), "up") {
				statusStyle = errorStyle
				statusIcon = "○"
			}
			content.WriteString(fmt.Sprintf("%s %-15s %s\n",
				statusStyle.Render(statusIcon),
				statValueStyle.Render(name),
				statLabelStyle.Render(status)))
		}
	}

	width := m.width - 4
	if width < 60 {
		width = 60
	}
	return boxStyle.Width(width).Render(content.String())
}

func (m Model) renderWireGuard() string {
	var content strings.Builder
	content.WriteString(statLabelStyle.Render("WIREGUARD VPN") + "\n\n")

	if m.wgStatus == nil {
		content.WriteString(dimStyle.Render("Loading WireGuard status..."))
		return boxStyle.Width(70).Render(content.String())
	}

	if !m.wgStatus.Running {
		content.WriteString(errorStyle.Render("● WireGuard not running\n\n"))
		if m.wgStatus.Message != "" {
			content.WriteString(dimStyle.Render(m.wgStatus.Message))
		} else {
			content.WriteString(dimStyle.Render("Start with: docker compose --profile vpn up -d"))
		}
		return boxStyle.Width(70).Render(content.String())
	}

	content.WriteString(fmt.Sprintf("%s %s\n",
		statLabelStyle.Render("Status:"),
		successStyle.Render("● Running")))
	content.WriteString(fmt.Sprintf("%s %s\n",
		statLabelStyle.Render("Port:"),
		statValueStyle.Render("51820/udp")))
	content.WriteString(fmt.Sprintf("%s %s\n\n",
		statLabelStyle.Render("Subnet:"),
		statValueStyle.Render("10.13.13.0/24")))

	// Peer selection
	content.WriteString(statLabelStyle.Render("SELECT PEER:") + "\n")
	for i := 1; i <= m.wgPeerCount; i++ {
		prefix := "  "
		style := lipgloss.NewStyle()
		if i == m.wgSelectedPeer {
			prefix = "▶ "
			style = selectedStyle
		}
		content.WriteString(style.Render(fmt.Sprintf("%speer%d", prefix, i)) + "\n")
	}

	content.WriteString("\n")

	// Show QR code if loaded
	if m.wgQR != nil && m.wgQR.Peer == m.wgSelectedPeer {
		if m.wgQR.Error != "" {
			content.WriteString(errorStyle.Render("Error: " + m.wgQR.Error) + "\n")
		} else {
			// Render QR code directly in terminal
			if m.wgQR.QR != "" {
				content.WriteString(statLabelStyle.Render("QR CODE (scan with WireGuard app):") + "\n\n")
				qrArt := RenderQRToTerminal(m.wgQR.QR)
				content.WriteString(qrArt)
				content.WriteString("\n")
			}

			content.WriteString(statLabelStyle.Render("CONFIG:") + "\n")
			// Show first few lines of config
			lines := strings.Split(m.wgQR.Config, "\n")
			for i, line := range lines {
				if i >= 6 {
					content.WriteString(dimStyle.Render("  ...") + "\n")
					break
				}
				content.WriteString(dimStyle.Render("  "+line) + "\n")
			}
		}
	} else if m.loading {
		content.WriteString(m.spinner.View() + " Loading QR code...")
	}

	content.WriteString("\n" + helpStyle.Render("↑/↓: select peer • Enter: show QR code"))

	return boxStyle.Width(70).Render(content.String())
}
