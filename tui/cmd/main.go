package main

import (
	"fmt"
	"os"

	"github.com/privacy-pi/tui/internal/ui"

	tea "charm.land/bubbletea/v2"
)

func main() {
	p := tea.NewProgram(ui.NewModel())
	if _, err := p.Run(); err != nil {
		fmt.Fprintf(os.Stderr, "Error: %v\n", err)
		os.Exit(1)
	}
}
