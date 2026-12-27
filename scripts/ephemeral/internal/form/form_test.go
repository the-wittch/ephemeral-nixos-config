package form

import (
	"encoding/json"
	"errors"
	"reflect"
	"strings"
	"testing"

	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"
)

const questions = `{
  "title": "test", "notes": ["What this is about, in a line that's long enough to need two of them in a window that isn't wide."],
  "fields": [
    {"id": "size", "type": "choice", "label": "Size", "value": "big",
     "options": [{"value": "big", "label": "Big", "help": "all of it"}, {"value": "small", "label": "Small", "help": "less"}]},
    {"id": "", "type": "heading", "label": "More"},
    {"id": "name", "type": "text", "label": "Name", "value": "", "help": "such as media"},
    {"id": "place", "type": "text", "label": "Place", "value": "", "follow": {"id": "name", "prefix": "/mnt/"}},
    {"id": "secret", "type": "password", "label": "Password", "value": ""},
    {"id": "extra", "type": "tick", "label": "Something extra", "value": "false", "when": {"size": ["big"]}},
    {"id": "which", "type": "choice", "label": "Which", "value": "best", "fallback": "good", "unless": {"extra": ["true"]},
     "options": [{"value": "good", "label": "Good"}, {"value": "best", "label": "Best", "when": {"size": ["big"]}}]},
    {"id": "", "type": "heading", "label": "Only when small"},
    {"id": "", "type": "note", "label": "One thing isn't asked about here.", "when": {"size": ["small"]}}
  ],
  "actions": [{"value": "go", "label": "Save and go"}, {"value": "save", "label": "Save"}]
}`

// checker stands in for the command: it keeps the answers it's asked about and says what it's told to
type checker struct {
	got   map[string]string
	args  []string
	says  string
	fails error
}

func (c *checker) run(in []byte, args ...string) ([]byte, error) {
	c.args, c.got = args, nil
	if err := json.Unmarshal(in, &c.got); err != nil {
		return nil, err
	}
	return []byte(c.says), c.fails
}

func start(t *testing.T) (model, *checker) {
	t.Helper()
	var q Questions
	if err := json.Unmarshal([]byte(questions), &q); err != nil {
		t.Fatal(err)
	}
	c := &checker{says: `{"errors": {}, "changes": []}`}
	return newModel(q, "v1.0.0", c.run), c
}

var named = map[string]tea.KeyPressMsg{
	"enter": {Code: tea.KeyEnter}, "esc": {Code: tea.KeyEscape}, "up": {Code: tea.KeyUp}, "down": {Code: tea.KeyDown},
	"tab": {Code: tea.KeyTab}, "shift+tab": {Code: tea.KeyTab, Mod: tea.ModShift}, "space": {Code: tea.KeySpace, Text: " "},
	"backspace": {Code: tea.KeyBackspace}, "ctrl+c": {Code: 'c', Mod: tea.ModCtrl},
}

func send(m model, msg tea.Msg) (model, tea.Cmd) {
	next, cmd := m.Update(msg)
	return next.(model), cmd
}

// press sends keys by name, or types what isn't one
func press(m model, keys ...string) (model, tea.Cmd) {
	var cmd tea.Cmd
	for _, k := range keys {
		if msg, ok := named[k]; ok {
			m, cmd = send(m, msg)
			continue
		}
		for _, r := range k {
			m, cmd = send(m, tea.KeyPressMsg{Code: r, Text: string(r)})
		}
	}
	return m, cmd
}

// goTo walks to a field with the keys, whichever way it is
func goTo(t *testing.T, m model, id string) model {
	t.Helper()
	for range m.fields {
		m, _ = press(m, "up")
	}
	for range m.fields {
		if m.cursor < len(m.fields) && m.fields[m.cursor].ID == id {
			return m
		}
		m, _ = press(m, "down")
	}
	t.Fatalf("there's no way to %s", id)
	return m
}

// review goes to the button and lets the command check the answers
func review(t *testing.T, m model) model {
	t.Helper()
	for range m.fields {
		m, _ = press(m, "tab")
	}
	m, cmd := press(m, "enter")
	if m.step != checking || cmd == nil {
		t.Fatal("the button didn't check the answers")
	}
	m, _ = send(m, cmd())
	return m
}

func text(m model) string { return ansi.Strip(m.View().Content) }

func quits(cmd tea.Cmd) bool {
	if cmd == nil {
		return false
	}
	_, ok := cmd().(tea.QuitMsg)
	return ok
}

func TestARefusedAnswerKeepsEverything(t *testing.T) {
	m, c := start(t)
	m = goTo(t, m, "name")
	m, _ = press(m, "media")
	m = goTo(t, m, "secret")
	m, _ = press(m, "hunter2")
	c.says = `{"errors": {"name": "there's one called media", "which": "not that one"}, "changes": []}`
	m = review(t, m)
	if m.step != filling || m.fields[m.cursor].ID != "name" {
		t.Fatalf("not back at the first field that's wrong, but at %d", m.cursor)
	}
	if s := text(m); !strings.Contains(s, "there's one called media") || !strings.Contains(s, "not that one") {
		t.Errorf("the reasons aren't there:\n%s", s)
	}
	want := map[string]string{"size": "big", "name": "media", "place": "/mnt/media", "secret": "hunter2", "extra": "false", "which": "best"}
	if !reflect.DeepEqual(m.answers(), want) {
		t.Errorf("the answers are %v", m.answers())
	}
	m, _ = press(m, "2")
	if s := text(m); strings.Contains(s, "there's one called media") || !strings.Contains(s, "not that one") {
		t.Errorf("only the reason for the changed field goes:\n%s", s)
	}
	c.says = `{"errors": {}, "changes": [{"name": "Name", "from": "none", "to": "media2"}], "notes": ["mind this"]}`
	m = review(t, m)
	want["name"], want["place"] = "media2", "/mnt/media2"
	if !reflect.DeepEqual(c.got, want) || !reflect.DeepEqual(c.args, []string{"--check"}) {
		t.Errorf("the command was asked about %v with %v", c.got, c.args)
	}
	if s := text(m); m.step != reviewing || !strings.Contains(s, "media2") || !strings.Contains(s, "mind this") {
		t.Errorf("the changes aren't there:\n%s", s)
	}
}

func TestTheReviewCanBeLeftAndFinished(t *testing.T) {
	m, _ := start(t)
	m = goTo(t, m, "name")
	m, _ = press(m, "media")
	for _, back := range [][]string{{"esc"}, {"down", "down", "down", "enter"}} {
		m = review(t, m)
		if s := text(m); !strings.Contains(s, "Nothing changes.") {
			t.Errorf("it doesn't say that nothing changes:\n%s", s)
		}
		m, _ = press(m, back...)
		if m.step != filling || m.answer != nil {
			t.Fatalf("%v doesn't go back", back)
		}
	}
	m = review(t, m)
	m, cmd := press(m, "down", "down", "enter")
	var got map[string]string
	if err := json.Unmarshal(m.answer, &got); err != nil || !quits(cmd) {
		t.Fatalf("not finished: %v", err)
	}
	if got["action"] != "save" || got["name"] != "media" {
		t.Errorf("it hands over %v", got)
	}
}

func TestAnEnterThatsHeldDownPicksNothing(t *testing.T) {
	m, _ := start(t)
	m = goTo(t, m, "name")
	m, _ = press(m, "media")
	for range m.fields {
		m, _ = press(m, "down")
	}
	// it asks for the review, and keeps arriving once that's there
	for range 200 {
		var cmd tea.Cmd
		m, cmd = press(m, "enter")
		if m.step == checking && cmd != nil {
			m, _ = send(m, cmd())
		} else if quits(cmd) {
			t.Fatal("it went on past the review")
		}
	}
	if m.step != reviewing || m.answer != nil {
		t.Fatalf("it's not waiting in the review:\n%s", text(m))
	}
	if m, cmd := press(m, "down", "enter"); !quits(cmd) || m.answer == nil {
		t.Error("then moving to one and pressing enter doesn't pick it")
	}
}

func TestLeavingHandsOverNothing(t *testing.T) {
	m, _ := start(t)
	if _, cmd := press(m, "esc"); !quits(cmd) {
		t.Error("esc doesn't leave a form that's as it was")
	}
	m = goTo(t, m, "name")
	m, _ = press(m, "media")
	m, cmd := press(m, "esc")
	if quits(cmd) || !strings.Contains(text(m), "Leave without saving?") {
		t.Fatal("esc left with an answer in it")
	}
	m, _ = press(m, "esc")
	if m.step != filling || m.find("name").input.Value() != "media" {
		t.Error("staying lost the answer")
	}
	m, _ = press(m, "!")
	if m.find("name").input.Value() != "media!" {
		t.Error("typing doesn't go on after staying")
	}
	left, cmd := press(m, "esc", "enter")
	if !quits(cmd) || left.answer != nil {
		t.Error("leaving handed something over")
	}
	m = review(t, m)
	if m, cmd := press(m, "ctrl+c"); !quits(cmd) || m.answer != nil {
		t.Error("ctrl+c doesn't leave the review with nothing")
	}
}

func TestFieldsShowForTheirAnswers(t *testing.T) {
	m, _ := start(t)
	if strings.Contains(strings.ToLower(text(m)), "only when small") {
		t.Errorf("there's a heading with nothing under it:\n%s", text(m))
	}
	m = goTo(t, m, "size")
	m, _ = press(m, "enter", "down", "enter")
	want := map[string]string{"size": "small", "name": "", "place": "", "secret": "", "which": "good"}
	if !reflect.DeepEqual(m.answers(), want) {
		t.Errorf("small asks for %v", m.answers())
	}
	if s := text(m); strings.Contains(s, "Something extra") || !strings.Contains(s, "One thing isn't asked") {
		t.Errorf("the wrong fields are there:\n%s", s)
	}
	if !strings.Contains(strings.ToLower(text(m)), "only when small") {
		t.Errorf("the heading isn't there:\n%s", text(m))
	}
	m, _ = press(m, "enter", "up", "enter")
	if got := m.answers()["which"]; got != "best" {
		t.Errorf("going back to big makes it %q", got)
	}
	m = goTo(t, m, "extra")
	m, _ = press(m, "space")
	if _, there := m.answers()["which"]; there || m.answers()["extra"] != "true" {
		t.Errorf("a tick doesn't hide what it should: %v", m.answers())
	}
	m, _ = press(m, "x")
	if m.answers()["extra"] != "false" {
		t.Error("x doesn't take a tick away")
	}
}

func TestAnOpenChoiceCanBeLeftAsItWas(t *testing.T) {
	m, _ := start(t)
	m = goTo(t, m, "size")
	m, _ = press(m, "enter", "down", "esc")
	if m.step != filling || m.answers()["size"] != "big" || m.fields[0].edited {
		t.Errorf("esc picked %q", m.answers()["size"])
	}
}

func TestAFieldThatsTypedInStopsFollowing(t *testing.T) {
	m, _ := start(t)
	m = goTo(t, m, "place")
	m, _ = press(m, "/srv")
	m = goTo(t, m, "name")
	m, _ = press(m, "media")
	if got := m.answers()["place"]; got != "/srv" {
		t.Errorf("the place became %q", got)
	}
}

func TestThePasswordIsNeverShown(t *testing.T) {
	m, c := start(t)
	m = goTo(t, m, "secret")
	m, _ = press(m, "hunter2")
	m, _ = send(m, tea.PasteMsg{Content: "-pasted q\n"})
	if got := m.answers()["secret"]; got != "hunter2-pasted q" {
		t.Errorf("it's %q", got)
	}
	seen := text(m)
	c.says = `{"errors": {"secret": "too short"}}`
	m = review(t, m)
	seen += text(m)
	c.says = `{"errors": {}, "changes": [{"name": "Name", "from": "", "to": "media"}]}`
	m = review(t, m)
	seen += text(m)
	if strings.Contains(seen, "hunter2") || strings.Contains(seen, "pasted") {
		t.Errorf("the password is on the screen:\n%s", seen)
	}
}

func TestACommandThatFailsSaysSo(t *testing.T) {
	m, c := start(t)
	m = goTo(t, m, "name")
	m, _ = press(m, "media")
	c.fails = errors.New("settings.json isn't valid JSON")
	m = review(t, m)
	if m.step != filling || !strings.Contains(text(m), "settings.json isn't valid JSON") || m.answers()["name"] != "media" {
		t.Errorf("it doesn't say what went wrong:\n%s", text(m))
	}
	c.fails, c.says = nil, `{"errors": {"gone": "that isn't there any more"}}`
	m = review(t, m)
	if m.step != filling || !strings.Contains(text(m), "that isn't there any more") {
		t.Errorf("a reason for a field that isn't shown is lost:\n%s", text(m))
	}
}

func TestEveryScreenFitsItsWindow(t *testing.T) {
	long := strings.Repeat("a long answer ", 12)
	for _, size := range [][2]int{{120, 40}, {80, 24}, {60, 20}, {30, 6}} {
		m, c := start(t)
		m, _ = send(m, tea.WindowSizeMsg{Width: size[0], Height: size[1]})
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
		fits("the form", "Size")
		m, _ = press(m, "enter", "down")
		fits("a choice", "Small")
		m, _ = press(m, "esc")
		for _, f := range []string{"Name", "Place", "Password", "Something extra", "Which"} {
			m, _ = press(m, "down")
			fits(f, f)
			if m.fields[m.cursor].typed() {
				m, _ = press(m, "typed")
				if want := map[bool]string{true: "typed", false: "*****"}[f != "Password"]; !strings.Contains(text(m), want) {
					t.Errorf("%v: what's typed in %s isn't there:\n%s", size, f, text(m))
				}
				m, _ = press(m, long)
				fits(f+", filled in", f)
			}
		}
		c.says = `{"errors": {"place": "` + long + `"}}`
		m = review(t, m)
		fits("a reason", "Place")
		c.says = `{"errors": {}, "changes": [{"name": "Name", "from": "short", "to": "a line of its own, end"}]}`
		m = review(t, m)
		if size[1] > 6 { // the smallest one has to be scrolled
			fits("a change that doesn't fit next to its name", "end")
		}
		m, _ = press(m, "esc")
		c.says = `{"errors": {}, "changes": [{"name": "Name", "from": "` + long + `", "to": "` + long + `"}], "notes": ["` + long + `"]}`
		m = review(t, m)
		fits("the review", "Save and go")
	}
}
