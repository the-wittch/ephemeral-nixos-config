// Package picker shows the app list on one screen: categories on the left, their apps on the
// right, and a search across all of them. Ticking changes nothing by itself; what's different is
// shown at the end, and the command saves it.
package picker

import (
	"encoding/json"
	"fmt"
	"strings"
	"unicode"

	"charm.land/bubbles/v2/textinput"
	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"

	"ephemeral/internal/keys"
	"ephemeral/internal/screen"
	"ephemeral/internal/style"
)

// Offer is what the command prints with --form.
type Offer struct {
	Notes      []string        `json:"notes"`
	Categories []string        `json:"categories"`
	Apps       []App           `json:"apps"`
	Actions    []screen.Action `json:"actions"`
}

// App is one line of the list.
type App struct {
	ID          string `json:"id"`
	Label       string `json:"label"`
	Category    string `json:"category"`
	Description string `json:"description"`
	Unfree      bool   `json:"unfree"`
	Flatpak     bool   `json:"flatpak"`
	Warn        string `json:"warn"`
	Picked      bool   `json:"picked"` // in apps.json when the screen started
}

// Answer is what's different when it's finished. The command puts that on what apps.json has by
// then, so an app another command added meanwhile stays.
type Answer struct {
	Add    []string `json:"add"`
	Remove []string `json:"remove"`
	Action string   `json:"action"`
}

type step int

const (
	browsing step = iota // the cursor is in the menu
	ticking              // in the apps of a category, or what the search found
	reviewing
	leaving
)

type model struct {
	offer   Offer
	ticked  map[string]bool
	menu    int // the search, the categories, the review, leaving
	app     int // in the apps shown
	step    step
	search  textinput.Model
	review  screen.Review
	release string
	width   int
	height  int
	answer  *Answer // set once it's finished
}

func newModel(o Offer, release string) model {
	m := model{offer: o, ticked: map[string]bool{}, release: release, width: 80, height: 24,
		search: screen.Input("", "a name, or what it does")}
	for _, a := range o.Apps {
		m.ticked[a.ID] = a.Picked
	}
	return m
}

func (m model) searching() bool  { return m.menu == 0 }
func (m model) reviewLine() int  { return len(m.offer.Categories) + 1 }
func (m model) leaveLine() int   { return len(m.offer.Categories) + 2 }
func (m model) category() string { return m.offer.Categories[m.menu-1] }

// words are the parts of a text a search looks at the start of
func words(s string) []string {
	return strings.FieldsFunc(strings.ToLower(s), func(r rune) bool { return !unicode.IsLetter(r) && !unicode.IsDigit(r) })
}

// found is whether every word of the search starts a word of the app's name or description
func (a App) found(query string) bool {
	text := words(a.Label + " " + a.Description)
	// a name such as 7-Zip or KeePassXC is also found written without its breaks
	text = append(text, strings.Join(words(a.Label), ""), strings.ToLower(a.ID))
	for _, q := range words(query) {
		hit := false
		for _, w := range text {
			hit = hit || strings.HasPrefix(w, q)
		}
		if !hit {
			return false
		}
	}
	return true
}

// apps are the ones on the right for the line the menu is on
func (m model) apps() []App {
	var out []App
	for _, a := range m.offer.Apps {
		if m.searching() && a.found(m.search.Value()) ||
			!m.searching() && m.menu < m.reviewLine() && a.Category == m.category() {
			out = append(out, a)
		}
	}
	return out
}

func (m model) changed() (add, remove []App) {
	for _, a := range m.offer.Apps {
		switch {
		case m.ticked[a.ID] && !a.Picked:
			add = append(add, a)
		case !m.ticked[a.ID] && a.Picked:
			remove = append(remove, a)
		}
	}
	return add, remove
}

func (m model) pending() bool {
	add, remove := m.changed()
	return len(add)+len(remove) > 0
}

func (m model) Init() tea.Cmd { return textinput.Blink }

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.width, m.height = msg.Width, msg.Height
		if m.step == reviewing {
			m.review.Fit(m.changes(), m.room())
		}
		return m, nil
	case tea.KeyPressMsg:
		return m.key(keys.Plain(msg))
	case tea.PasteMsg:
		msg.Content = strings.TrimRight(msg.Content, "\r\n")
		return m.typing(msg)
	}
	return m.typing(msg)
}

// typing is for the search field, when it's in use
func (m model) typing(msg tea.Msg) (tea.Model, tea.Cmd) {
	if m.step != ticking || !m.searching() {
		return m, nil
	}
	was := m.search.Value()
	var cmd tea.Cmd
	m.search, cmd = m.search.Update(msg)
	if m.search.Value() != was {
		m.app = 0
	}
	return m, cmd
}

func (m model) key(k tea.KeyPressMsg) (tea.Model, tea.Cmd) {
	name := k.String()
	if name == "ctrl+c" {
		return m, tea.Quit
	}
	switch m.step {
	case browsing:
		return m.keyMenu(name)
	case ticking:
		return m.keyApps(name, k)
	case leaving:
		if name == "enter" || name == "y" {
			return m, tea.Quit
		}
		m.step = browsing
		return m, nil
	}
	picked, back := m.review.Key(name)
	if back {
		m.step = browsing
	}
	if picked == nil {
		return m, nil
	}
	m.answer = &Answer{Add: []string{}, Remove: []string{}, Action: picked.Value}
	add, remove := m.changed()
	for _, a := range add {
		m.answer.Add = append(m.answer.Add, a.ID)
	}
	for _, a := range remove {
		m.answer.Remove = append(m.answer.Remove, a.ID)
	}
	return m, tea.Quit
}

func (m model) keyMenu(name string) (tea.Model, tea.Cmd) {
	switch name {
	case "up", "k", "shift+tab":
		m.menu = max(0, m.menu-1)
	case "down", "j":
		m.menu = min(m.leaveLine(), m.menu+1)
	case "home":
		m.menu = 0
	case "end":
		m.menu = m.leaveLine()
	case "/":
		m.menu = 0
		return m.open()
	case "enter", "right", "tab", "l":
		switch {
		case m.menu < m.reviewLine():
			return m.open()
		case name != "enter":
		case m.menu == m.leaveLine():
			return m, tea.Quit
		default:
			// with nothing to save there's only the way back
			var actions []screen.Action
			if m.pending() {
				actions = m.offer.Actions
			}
			m.step, m.review = reviewing, screen.NewReview(actions)
			m.review.Fit(m.changes(), m.room())
		}
	case "esc", "q":
		if m.pending() {
			m.step = leaving
			return m, nil
		}
		return m, tea.Quit
	}
	return m, nil
}

func (m model) open() (tea.Model, tea.Cmd) {
	m.step, m.app = ticking, 0
	if m.searching() {
		return m, m.search.Focus()
	}
	return m, nil
}

func (m model) keyApps(name string, k tea.KeyPressMsg) (tea.Model, tea.Cmd) {
	apps := m.apps()
	last := max(0, len(apps)-1)
	page := max(1, m.room()-2)
	tick := name == "tab"
	switch name {
	case "up":
		m.app = max(0, m.app-1)
		return m, nil
	case "down":
		m.app = min(last, m.app+1)
		return m, nil
	case "pgup":
		m.app = max(0, m.app-page)
		return m, nil
	case "pgdown":
		m.app = min(last, m.app+page)
		return m, nil
	case "esc":
		if m.searching() && m.search.Value() != "" {
			m.search.SetValue("")
			m.app = 0
			return m, nil
		}
		return m.close()
	case "enter":
		return m.close()
	}
	if !m.searching() {
		switch name {
		case "k":
			m.app = max(0, m.app-1)
		case "j":
			m.app = min(last, m.app+1)
		case "home":
			m.app = 0
		case "end":
			m.app = last
		case "left", "h", "shift+tab":
			return m.close()
		case "/":
			m.menu = 0
			return m.open()
		case "space", "x":
			tick = true
		}
	}
	if tick {
		if m.app < len(apps) {
			m.ticked[apps[m.app].ID] = !m.ticked[apps[m.app].ID]
		}
		return m, nil
	}
	return m.typing(k)
}

func (m model) close() (tea.Model, tea.Cmd) {
	m.step = browsing
	m.search.Blur()
	return m, nil
}

// changes is what the review shows, with the warning of every app that's added
func (m model) changes() []string {
	add, remove := m.changed()
	out := []string{""}
	for _, a := range add {
		out = append(out, "  "+style.OKS.Render("+")+" "+a.Label)
	}
	for _, a := range remove {
		out = append(out, "  "+style.ErrorS.Render("-")+" "+a.Label)
	}
	if !m.pending() {
		out = append(out, "  Nothing changed.")
	}
	for _, a := range add {
		if a.Warn != "" {
			out = append(out, "")
			out = append(out, screen.Wrapped(a.Label+": "+a.Warn, m.width, 2, style.WarnS.Render)...)
		}
	}
	return out
}

func (m model) menuLines() []string {
	count := map[string]int{}
	for _, a := range m.offer.Apps {
		if m.ticked[a.ID] {
			count[a.Category]++
		}
	}
	rows := []string{"Search all apps"}
	for _, c := range m.offer.Categories {
		rows = append(rows, fmt.Sprintf("%s (%d)", c, count[c]))
	}
	rows = append(rows, "Review and save", "Quit without saving")
	for i, r := range rows {
		switch {
		case i != m.menu:
			rows[i] = "  " + r
		case m.step == browsing || m.step == leaving:
			rows[i] = style.Selected.Render(screen.Mark(true) + r)
		default:
			rows[i] = "  " + style.Bold.Render(r)
		}
	}
	return rows
}

// row is an app's line in w columns. The description gives way first, so what's said after it, such
// as that there's a warning, is always there.
func (m model) row(a App, on bool, w int) string {
	box := "[ ] "
	if m.ticked[a.ID] {
		box = style.OKS.Render("[x]") + " "
	}
	switch {
	case m.ticked[a.ID] && !a.Picked:
		box += style.OKS.Render("+") + " "
	case !m.ticked[a.ID] && a.Picked:
		box += style.ErrorS.Render("-") + " "
	}
	label, more, marks := a.Label, a.Description, ""
	if on {
		label = style.Bold.Render(label)
	}
	if m.searching() {
		more += " · " + a.Category
	}
	if a.Unfree {
		marks += " · unfree"
	}
	if a.Flatpak {
		marks += " · flatpak"
	}
	if a.Warn != "" {
		marks += " · read the warning"
	}
	line := screen.Mark(on) + box + label
	more = style.Fit(more, w-ansi.StringWidth(line)-ansi.StringWidth(marks)-2)
	return line + style.MutedS.Render("  "+more+marks)
}

// appLines are the right side, in w columns and h lines
func (m model) appLines(w, h int) []string {
	var head, foot []string
	switch {
	case m.searching():
		in := m.search
		in.SetWidth(max(w-13, 5))
		head = []string{style.MutedS.Render("Search  ") + in.View(), ""}
	case m.menu == m.reviewLine():
		return screen.Wrapped("Shows what's added and removed before anything is saved.", w, 0, style.MutedS.Render)
	case m.menu == m.leaveLine():
		return screen.Wrapped("Leaves apps.json as it is.", w, 0, style.MutedS.Render)
	}
	apps := m.apps()
	if m.step == ticking && m.app < len(apps) && apps[m.app].Warn != "" {
		foot = append([]string{""}, screen.Wrapped(style.G.Unverified+" "+apps[m.app].Warn, w, 0, style.WarnS.Render)...)
	}
	if h < 8 {
		// the list first; the warning comes again in the review
		foot = nil
		if len(head) > 0 {
			head = head[:1]
		}
	}
	var rows []string
	for i, a := range apps {
		rows = append(rows, m.row(a, m.step == ticking && i == m.app, w))
	}
	if len(rows) == 0 {
		rows = []string{style.MutedS.Render("No app here has that in its name or description.")}
	}
	rows = screen.Around(rows, m.app, max(1, h-len(head)-len(foot)))
	return append(append(head, rows...), foot...)
}

// room is how many lines there are between the header, which takes two, and the footer and the
// line above it
func (m model) room() int { return max(m.height-4, 1) }

// status is what's waiting to be saved
func (m model) status() string {
	add, remove := m.changed()
	var parts []string
	if len(add) > 0 {
		parts = append(parts, style.OKS.Render(fmt.Sprintf("%d to add", len(add))))
	}
	if len(remove) > 0 {
		parts = append(parts, style.ErrorS.Render(fmt.Sprintf("%d to remove", len(remove))))
	}
	if len(parts) > 0 {
		return "  " + strings.Join(parts, ", ") + style.MutedS.Render("; not saved yet")
	}
	if len(m.offer.Notes) > 0 {
		return "  " + style.MutedS.Render(m.offer.Notes[0])
	}
	return "  " + style.MutedS.Render("Nothing changed yet.")
}

func (m model) footer() string {
	switch {
	case m.step == leaving:
		return style.WarnS.Render("Leave without saving?") + "  " + style.Keys(m.width-24, "enter", "leave", "esc", "stay")
	case m.step == reviewing:
		return m.review.Footer(m.width)
	case m.step == ticking && m.searching():
		return style.Keys(m.width, "↑↓", "move", "tab", "tick or untick", "enter", "done", "esc", "clear")
	case m.step == ticking:
		return style.Keys(m.width, "↑↓", "move", "space", "tick or untick", "enter", "done", "/", "search")
	}
	return style.Keys(m.width, "↑↓", "move", "enter", "open", "/", "search", "esc", "leave")
}

func (m model) View() tea.View {
	title, h := "apps", m.room()
	var body []string
	left := 0
	menu := m.menuLines()
	for _, l := range menu {
		left = max(left, ansi.StringWidth(l))
	}
	left += 2
	switch {
	case m.step == reviewing:
		title += " · review"
		body = m.review.View(h)
	case m.width-left < 50:
		// one side at a time
		if m.step == ticking {
			body = m.appLines(m.width, h)
		} else {
			body = screen.Around(menu, m.menu, h)
		}
	default:
		menu = screen.Around(menu, m.menu, h)
		apps := m.appLines(m.width-left-2, h)
		for i := range min(h, max(len(menu), len(apps))) {
			var l, r string
			if i < len(menu) {
				l = menu[i]
			}
			if i < len(apps) {
				r = apps[i]
			}
			body = append(body, screen.Pad(l, left)+style.LineS.Render("│")+" "+r)
		}
	}
	for len(body) < h {
		body = append(body, "")
	}
	out := append(style.Header(m.width, title, m.release), body[:h]...)
	return screen.View(append(out, m.status(), m.footer()), m.width)
}

// Run asks the command for the apps, shows them, and hands it what's different.
func Run(argv []string, release string) error {
	out, err := screen.NewCommand(argv)(nil, "--form")
	if err != nil {
		return err
	}
	var o Offer
	if err := json.Unmarshal(out, &o); err != nil {
		return fmt.Errorf("couldn't read the app list: %w", err)
	}
	last, err := screen.Run(newModel(o, release))
	if err != nil {
		return err
	}
	if m, ok := last.(model); ok && m.answer != nil {
		answer, err := json.Marshal(m.answer)
		if err != nil {
			return err
		}
		return screen.Answer(answer)
	}
	return nil
}
