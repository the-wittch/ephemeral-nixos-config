// Package screen is what the screens of the shell commands share. A command starts one with
// `ephemeral --screen <name> <the command>...`, answers its questions when it's run as
// `<the command> --form` and `<the command> --check`, and gets what was picked on file
// descriptor 3. It does the checking and the saving; a screen only shows and collects.
package screen

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"strings"
	"syscall"

	"charm.land/bubbles/v2/textinput"
	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"

	"ephemeral/internal/style"
)

// Command runs the command that started the screen with some arguments, and returns what it
// printed. The input goes through a pipe, since a password can be in it.
type Command func(input []byte, args ...string) ([]byte, error)

// NewCommand is a Command for argv. What it says when it fails is the error.
func NewCommand(argv []string) Command {
	return func(input []byte, args ...string) ([]byte, error) {
		cmd := exec.Command(argv[0], append(argv[1:len(argv):len(argv)], args...)...)
		var out, said bytes.Buffer
		cmd.Stdin, cmd.Stdout, cmd.Stderr = bytes.NewReader(input), &out, &said
		if err := cmd.Run(); err != nil {
			if msg := strings.TrimSpace(said.String()); msg != "" {
				return nil, errors.New(strings.TrimPrefix(msg, "error: "))
			}
			return nil, fmt.Errorf("%s didn't work: %w", strings.Join(args, " "), err)
		}
		return out.Bytes(), nil
	}
}

var options = []tea.ProgramOption{tea.WithColorProfile(style.Profile), tea.WithOutput(screenOutput())}

// Run shows the screen until it quits, and returns it as it was then.
func Run(m tea.Model) (tea.Model, error) {
	// Bubble Tea quits on it as if that was picked, so the command wouldn't know
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGTERM)
	defer signal.Stop(stop)
	last, err := tea.NewProgram(m, options...).Run()
	select {
	case <-stop:
		return nil, errors.Join(errors.New("stopped by SIGTERM"), err)
	default:
		return last, err
	}
}

// View is a screen's lines, cut to the window.
func View(lines []string, width int) tea.View {
	for i := range lines {
		lines[i] = style.Fit(lines[i], width)
	}
	v := tea.NewView(strings.Join(lines, "\n"))
	v.AltScreen = true
	// ctrl+c works on a layout without Latin letters too
	v.KeyboardEnhancements.ReportAlternateKeys = true
	return v
}

// Answer hands what was picked to the command that started the screen. Nothing at all means it
// was left without picking.
func Answer(answer []byte) error {
	f := os.NewFile(3, "answers")
	if f == nil {
		return errors.New("--screen is for the ephemeral commands, which read what's picked from it")
	}
	_, err := f.Write(append(answer, '\n'))
	return errors.Join(err, f.Close())
}

// Input is a text field in the site's colours.
func Input(value, placeholder string) textinput.Model {
	in := textinput.New()
	in.Prompt = ""
	in.Placeholder = placeholder
	in.SetValue(value)
	field := textinput.StyleState{Placeholder: style.FaintS}
	in.SetStyles(textinput.Styles{Focused: field, Blurred: field,
		Cursor: textinput.CursorStyle{Color: style.BrandPrimary.Color(), Blink: true}})
	return in
}

// Pad makes a text w columns wide.
func Pad(s string, w int) string { return s + strings.Repeat(" ", max(0, w-ansi.StringWidth(s))) }

// Wrapped is a text in lines that fit in width, each indented.
func Wrapped(s string, width, indent int, render func(...string) string) []string {
	var out []string
	for _, l := range strings.Split(ansi.Wordwrap(s, max(width-indent-1, 10), ""), "\n") {
		out = append(out, strings.Repeat(" ", indent)+render(l))
	}
	return out
}

// Around is the part of lines that fits in h of them with line at in view.
func Around(lines []string, at, h int) []string {
	if len(lines) <= h {
		return lines
	}
	top := min(max(0, at-h/2), len(lines)-h)
	return lines[top : top+h]
}
