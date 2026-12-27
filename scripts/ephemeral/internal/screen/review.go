package screen

import (
	"fmt"

	"ephemeral/internal/style"
)

// Action is one way on from a review.
type Action struct {
	Value string `json:"value"`
	Label string `json:"label"`
	Help  string `json:"help"`
}

// Review is what's about to be saved, with what can be done about it below. The changes scroll
// when they don't fit, and the actions stay in view.
type Review struct {
	lines   []string
	actions []Action
	at      int // in actions; after the last is Back, and -1 until one is moved to
	top     int
	room    int
}

func NewReview(actions []Action) Review {
	return Review{at: -1, actions: append(actions[:len(actions):len(actions)], Action{Label: "Back", Help: "change something first"})}
}

// Key moves around. No action is on at first, so an enter that's still held down from the screen
// before picks nothing: a terminal sends it over and over, and can't be asked when it's let go.
// It returns the action that's picked, if one is, and whether to go back.
func (r *Review) Key(name string) (picked *Action, back bool) {
	switch name {
	case "up", "k", "shift+tab":
		if r.at < 0 {
			r.at = len(r.actions)
		}
		r.at = max(0, r.at-1)
	case "down", "j", "tab":
		r.at = min(len(r.actions)-1, r.at+1)
	case "pgup":
		r.top = max(0, r.top-r.room)
	case "pgdown":
		r.top = max(0, min(r.top+r.room, len(r.lines)-r.room))
	case "esc", "left":
		return nil, true
	case "enter":
		if r.at < 0 {
			return nil, false
		}
		if r.at == len(r.actions)-1 {
			return nil, true
		}
		return &r.actions[r.at], false
	}
	return nil, false
}

// Fit gives it the changes, wrapped for the window, and how many lines it can take.
func (r *Review) Fit(lines []string, h int) {
	r.lines = lines
	r.room = max(1, h-1-len(r.actions))
	r.top = max(0, min(r.top, len(r.lines)-r.room))
}

func (r Review) View(h int) []string {
	shown := r.lines[r.top:min(len(r.lines), r.top+r.room)]
	between := ""
	if above, below := r.top, len(r.lines)-r.top-len(shown); above+below > 0 {
		between = style.FaintS.Render(fmt.Sprintf("  %d more above, %d more below", above, below))
	}
	var actions []string
	for i, a := range r.actions {
		actions = append(actions, Button(i == r.at, a.Label, a.Help))
	}
	out := append([]string{}, shown...)
	if h > 3 {
		out = append(out, between)
	}
	return append(out, Around(actions, max(0, r.at), max(1, h-len(out)))...)
}

// Footer is the keys that do something in it.
func (r Review) Footer(width int) string {
	keys := []string{"↑↓", "move", "enter", "select", "esc", "back"}
	if r.at < 0 {
		keys = []string{"↑↓", "pick one", "esc", "back"}
	}
	if len(r.lines) > r.room {
		keys = append(keys, "pgup/pgdn", "scroll")
	}
	return style.Keys(width, keys...)
}

// Button is a line that does something when enter is pressed on it.
func Button(on bool, text, help string) string {
	if on {
		return "  " + style.Selected.Render(Mark(true)+text) + style.MutedS.Render("  "+help)
	}
	return "    " + text
}

// Mark is the column that shows which line the cursor is on.
func Mark(on bool) string {
	if on {
		return style.KeyS.Render(style.G.Cursor) + " "
	}
	return "  "
}
