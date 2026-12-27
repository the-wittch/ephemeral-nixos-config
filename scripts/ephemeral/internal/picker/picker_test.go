package picker

import (
	"fmt"
	"reflect"
	"strings"
	"testing"

	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"

	"ephemeral/internal/screen"
)

func offer() Offer {
	return Offer{
		Categories: []string{"Browsers", "Utilities", "System"},
		Apps: []App{
			{ID: "7zip", Label: "7-Zip", Category: "Utilities", Description: "archives of every kind", Picked: true},
			{ID: "brave", Label: "Brave", Category: "Browsers", Description: "a browser that blocks ads"},
			{ID: "docker", Label: "Docker", Category: "System", Description: "containers", Warn: "it adds you to the docker group, which is as good as root"},
			{ID: "firefox", Label: "Firefox", Category: "Browsers", Description: "the browser from Mozilla", Picked: true},
			{ID: "seal", Label: "Seal", Category: "Utilities", Description: "permissions of Flatpaks", Flatpak: true},
			{ID: "opera", Label: "Opera", Category: "Browsers", Description: "one more", Unfree: true},
		},
		Actions: []screen.Action{{Value: "rebuild", Label: "Save and rebuild"}, {Value: "save", Label: "Save"}},
	}
}

var named = map[string]tea.KeyPressMsg{
	"enter": {Code: tea.KeyEnter}, "esc": {Code: tea.KeyEscape}, "up": {Code: tea.KeyUp}, "down": {Code: tea.KeyDown},
	"tab": {Code: tea.KeyTab}, "space": {Code: tea.KeySpace, Text: " "}, "home": {Code: tea.KeyHome}, "end": {Code: tea.KeyEnd},
	"left": {Code: tea.KeyLeft}, "ctrl+c": {Code: 'c', Mod: tea.ModCtrl}, "pgdown": {Code: tea.KeyPgDown},
}

// press sends keys by name, or types what isn't one
func press(m model, names ...string) (model, tea.Cmd) {
	var cmd tea.Cmd
	send := func(k tea.KeyPressMsg) {
		var next tea.Model
		next, cmd = m.Update(k)
		m = next.(model)
	}
	for _, n := range names {
		if k, ok := named[n]; ok {
			send(k)
			continue
		}
		for _, r := range n {
			send(tea.KeyPressMsg{Code: r, Text: string(r)})
		}
	}
	return m, cmd
}

func text(m model) string { return ansi.Strip(m.View().Content) }

func quits(cmd tea.Cmd) bool {
	if cmd == nil {
		return false
	}
	_, ok := cmd().(tea.QuitMsg)
	return ok
}

func shown(m model) string {
	var out []string
	for _, a := range m.apps() {
		out = append(out, a.ID)
	}
	return strings.Join(out, " ")
}

func TestTickingInACategoryAndSaving(t *testing.T) {
	m := newModel(offer(), "v1.0.0")
	m, _ = press(m, "down", "enter")
	if got := shown(m); got != "brave firefox opera" {
		t.Fatalf("Browsers has %s", got)
	}
	m, _ = press(m, "space", "down", "x")
	if s := text(m); !strings.Contains(s, "1 to add, 1 to remove") || !strings.Contains(s, "[x] + Brave") || !strings.Contains(s, "[ ] - Firefox") {
		t.Errorf("what's pending isn't there:\n%s", s)
	}
	m, _ = press(m, "enter", "end", "up", "enter")
	if s := text(m); m.step != reviewing || !strings.Contains(s, "+ Brave") || !strings.Contains(s, "- Firefox") {
		t.Fatalf("the review isn't there:\n%s", s)
	}
	m, _ = press(m, "esc")
	if m.step != browsing || !m.pending() {
		t.Fatal("going back from the review lost the ticks")
	}
	m, cmd := press(m, "enter", "enter", "enter")
	if m.step != reviewing || quits(cmd) || m.answer != nil {
		t.Fatal("an enter that's held down picks something in the review")
	}
	m, cmd = press(m, "down", "down", "enter")
	want := &Answer{Add: []string{"brave"}, Remove: []string{"firefox"}, Action: "save"}
	if !quits(cmd) || !reflect.DeepEqual(m.answer, want) {
		t.Errorf("it hands over %+v", m.answer)
	}
}

func TestTickingTwiceChangesNothing(t *testing.T) {
	m := newModel(offer(), "v1.0.0")
	m, _ = press(m, "down", "enter", "space", "space", "enter", "end", "up", "enter")
	if s := text(m); !strings.Contains(s, "Nothing changed.") || strings.Contains(s, "Save and rebuild") {
		t.Errorf("there's something to save:\n%s", s)
	}
	if m, _ = press(m, "down", "enter"); m.step != browsing || m.answer != nil {
		t.Error("the only way from there isn't back")
	}
	if _, cmd := press(m, "esc"); !quits(cmd) {
		t.Error("it asks before leaving with nothing changed")
	}
}

func TestSearchTicksAndUnticks(t *testing.T) {
	m := newModel(offer(), "v1.0.0")
	for query, want := range map[string]string{
		"brow": "brave firefox", "browser moz": "firefox", "rowser": "", "7z": "7zip", "7-zip": "7zip", "FIRE": "firefox",
		"of every": "7zip", "": "7zip brave docker firefox seal opera",
	} {
		found, _ := press(m, "/", query)
		if got := shown(found); got != want {
			t.Errorf("%q finds %q, want %q", query, got, want)
		}
	}
	m, _ = press(m, "enter", "brow", "tab", "down", "tab")
	if !m.ticked["brave"] || m.ticked["firefox"] || m.step != ticking || m.search.Value() != "brow" {
		t.Errorf("ticking while searching gave %v, in %q", m.ticked, m.search.Value())
	}
	m, _ = press(m, "esc")
	if m.search.Value() != "" || m.step != ticking {
		t.Error("esc doesn't clear the search first")
	}
	// letters and spaces go into the search and tick nothing
	was := m.ticked["7zip"]
	m, _ = press(m, "x", "space", "j")
	if m.search.Value() != "x j" || m.ticked["7zip"] != was {
		t.Errorf("typing went to the list: %q", m.search.Value())
	}
	if s := text(m); !strings.Contains(s, "No app here has that") {
		t.Errorf("it doesn't say that nothing was found:\n%s", s)
	}
	// with nothing found there's nothing to tick
	m, _ = press(m, "tab", "esc", "esc")
	if m.step != browsing || !m.pending() {
		t.Error("leaving the search lost the ticks")
	}
}

func TestAWarningIsShownAndShownAgain(t *testing.T) {
	m := newModel(offer(), "v1.0.0")
	m, _ = press(m, "down", "down", "down", "enter")
	if s := text(m); !strings.Contains(s, "read the warning") || !strings.Contains(s, "it adds you to the docker group") {
		t.Errorf("the warning isn't there:\n%s", s)
	}
	m, _ = press(m, "space", "enter", "end", "up", "enter")
	if s := text(m); !strings.Contains(s, "Docker: it adds you") {
		t.Errorf("the review doesn't warn:\n%s", s)
	}
}

func TestLeavingHandsOverNothing(t *testing.T) {
	m := newModel(offer(), "v1.0.0")
	m, _ = press(m, "down", "enter", "space", "enter")
	asked, cmd := press(m, "esc")
	if quits(cmd) || !strings.Contains(text(asked), "Leave without saving?") {
		t.Error("esc leaves with something pending")
	}
	if stay, _ := press(asked, "esc"); stay.step != browsing || !stay.pending() {
		t.Error("staying lost the ticks")
	}
	for _, way := range [][]string{{"esc", "enter"}, {"end", "enter"}, {"ctrl+c"}, {"enter", "ctrl+c"}, {"end", "up", "enter", "ctrl+c"}} {
		if left, cmd := press(m, way...); !quits(cmd) || left.answer != nil {
			t.Errorf("%v doesn't leave with nothing", way)
		}
	}
}

func TestEveryScreenFitsItsWindow(t *testing.T) {
	o := offer()
	o.Notes = []string{"These are the apps for plasma, which the next rebuild changes to; gnome is running now."}
	for i := range 60 {
		o.Apps = append(o.Apps, App{ID: fmt.Sprint("app", i), Label: fmt.Sprintf("App %d", i), Category: "System",
			Description: strings.Repeat("does things ", 10), Warn: strings.Repeat("mind this ", 20)})
	}
	for _, size := range [][2]int{{140, 45}, {80, 24}, {60, 20}, {30, 6}} {
		m := newModel(o, "v1.0.0")
		next, _ := m.Update(tea.WindowSizeMsg{Width: size[0], Height: size[1]})
		m = next.(model)
		fits := func(what, want string) {
			t.Helper()
			lines := strings.Split(m.View().Content, "\n")
			if len(lines) > size[1] {
				t.Errorf("%v: %s takes %d lines", size, what, len(lines))
			}
			for _, l := range lines {
				if ansi.StringWidth(l) > size[0] {
					t.Errorf("%v: %s has a line of %d: %q", size, what, ansi.StringWidth(l), ansi.Strip(l))
				}
			}
			if !strings.Contains(text(m), want) {
				t.Errorf("%v: %s doesn't show %q:\n%s", size, what, want, text(m))
			}
		}
		fits("the menu", "Search all apps")
		m, _ = press(m, "end")
		fits("its end", "Quit without saving")
		m, _ = press(m, "up", "up", "enter")
		fits("a category", "Docker")
		if size[0] >= 80 && strings.Count(text(m), "read the warning") < 5 {
			t.Errorf("%v: long descriptions hide that there's a warning:\n%s", size, text(m))
		}
		for range 61 {
			m, _ = press(m, "space", "down")
		}
		fits("its end", "App 59")
		m, _ = press(m, "/", strings.Repeat("things ", 20))
		fits("a search", "things")
		m, _ = press(m, "enter", "end", "up", "enter")
		fits("the review", "Save and rebuild")
	}
}
