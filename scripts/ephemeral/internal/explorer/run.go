package explorer

import "ephemeral/internal/screen"

// Run opens the explorer, reading everything from `engine persistence --children`.
func Run(engine string) error {
	_, err := screen.Run(newModel(engineLoader(engine)))
	return err
}
