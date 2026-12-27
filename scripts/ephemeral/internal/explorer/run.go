package explorer

import (
	tea "charm.land/bubbletea/v2"

	"ephemeral/internal/style"
)

// Run opens the explorer, reading everything from `engine persistence --children`.
func Run(engine string) error {
	_, err := tea.NewProgram(newModel(engineLoader(engine)), tea.WithColorProfile(style.Profile)).Run()
	return err
}
