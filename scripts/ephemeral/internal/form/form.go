// Package form shows a command's questions on one screen: every field can be gone back to, what
// the command refuses stays in its field with the reason next to it, and the changes are shown
// before anything is saved. Which fields there are, what they may be and what an answer changes
// is all the command's to say.
package form

import (
	"encoding/json"
	"fmt"
	"slices"
	"strings"

	"charm.land/bubbles/v2/textinput"
	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"

	"ephemeral/internal/keys"
	"ephemeral/internal/screen"
	"ephemeral/internal/style"
)

// Questions is what the command prints with --form.
type Questions struct {
	Title   string          `json:"title"`
	Notes   []string        `json:"notes"`
	Fields  []Field         `json:"fields"`
	Actions []screen.Action `json:"actions"`
}

// Conditions has, for fields by their id, the values they're about.
type Conditions map[string][]string

// Field is one question, or a line between them.
type Field struct {
	ID    string `json:"id"`
	Type  string `json:"type"` // choice, tick, text, password, heading or note
	Label string `json:"label"`
	Help  string `json:"help"`
	Value string `json:"value"` // a tick's is true or false
	// for a choice whose value isn't offered with the other answers
	Fallback    string     `json:"fallback"`
	Placeholder string     `json:"placeholder"`
	Options     []Option   `json:"options"`
	When        Conditions `json:"when"`   // shown only when each of these has one of its values
	Unless      Conditions `json:"unless"` // and none of these does
	Follow      *Follow    `json:"follow"`
}

// Follow fills a text field from another one until it's typed in.
type Follow struct {
	ID     string `json:"id"`
	Prefix string `json:"prefix"`
}

// Option is one value of a choice.
type Option struct {
	Value string     `json:"value"`
	Label string     `json:"label"`
	Help  string     `json:"help"`
	When  Conditions `json:"when"`
}

// Result is what the command prints for a set of answers with --check.
type Result struct {
	Errors  map[string]string `json:"errors"` // by the field's id
	Changes []Change          `json:"changes"`
	Notes   []string          `json:"notes"`
}

// Change is one thing that saving the answers changes.
type Change struct {
	Name string `json:"name"`
	From string `json:"from"`
	To   string `json:"to"`
}

type step int

const (
	filling step = iota
	picking      // a choice's values are open
	checking
	reviewing
	leaving
)

type field struct {
	Field
	input  textinput.Model
	edited bool
}

type model struct {
	q       Questions
	fields  []field
	cursor  int // in fields; len(fields) is the button below them
	option  int // in an open choice's options
	step    step
	review  screen.Review
	result  Result
	failed  string // the command itself went wrong, or a field that isn't shown did
	command screen.Command
	release string
	width   int
	height  int
	answer  []byte // set once it's finished
}

type checkedMsg struct {
	result Result
	err    error
}

func newModel(q Questions, release string, command screen.Command) model {
	m := model{q: q, release: release, command: command, width: 80, height: 24}
	for _, f := range q.Fields {
		n := field{Field: f}
		if n.typed() {
			n.input = screen.Input(f.Value, f.Placeholder)
			if f.Type == "password" {
				n.input.EchoMode = textinput.EchoPassword
			}
		}
		m.fields = append(m.fields, n)
	}
	m.cursor = m.next(-1, 1)
	m.focus()
	return m
}

func (f field) typed() bool { return f.Type == "text" || f.Type == "password" }
func (f field) asks() bool  { return f.Type != "heading" && f.Type != "note" }

func (m model) find(id string) *field {
	for i := range m.fields {
		if m.fields[i].ID == id && id != "" && m.shown(m.fields[i]) {
			return &m.fields[i]
		}
	}
	return nil
}

func (m model) holds(c Conditions, id string) bool {
	f := m.find(id)
	return f != nil && slices.Contains(c[id], m.value(*f))
}

func (m model) all(c Conditions) bool {
	for id := range c {
		if !m.holds(c, id) {
			return false
		}
	}
	return true
}

func (m model) shown(f field) bool {
	for id := range f.Unless {
		if m.holds(f.Unless, id) {
			return false
		}
	}
	return m.all(f.When)
}

// bare is whether nothing is shown under the heading at i
func (m model) bare(i int) bool {
	for _, f := range m.fields[i+1:] {
		if f.Type == "heading" {
			return true
		}
		if m.shown(f) {
			return false
		}
	}
	return true
}

func (m model) options(f field) []Option {
	var out []Option
	for _, o := range f.Options {
		if m.all(o.When) {
			out = append(out, o)
		}
	}
	return out
}

func (m model) value(f field) string {
	switch {
	case f.typed():
		return f.input.Value()
	case f.Type == "choice" && !slices.ContainsFunc(m.options(f), func(o Option) bool { return o.Value == f.Value }):
		return f.Fallback
	}
	return f.Value
}

// next is the first field from i that can be answered, in direction d; past the last is the button
func (m model) next(i, d int) int {
	for i += d; i >= 0 && i < len(m.fields); i += d {
		if m.fields[i].asks() && m.shown(m.fields[i]) {
			return i
		}
	}
	if i < 0 {
		return m.cursor
	}
	return len(m.fields)
}

// focus puts the text cursor in the field the cursor is on, and nowhere else
func (m *model) focus() tea.Cmd {
	var cmd tea.Cmd
	for i := range m.fields {
		if !m.fields[i].typed() {
			continue
		}
		if i == m.cursor && m.step == filling {
			cmd = m.fields[i].input.Focus()
		} else {
			m.fields[i].input.Blur()
		}
	}
	return cmd
}

func (m *model) move(d int) tea.Cmd {
	m.cursor = m.next(m.cursor, d)
	return m.focus()
}

// changed is after an answer: a reason to refuse it no longer holds, and fields that follow it do
func (m *model) changed(i int) {
	f := &m.fields[i]
	f.edited = true
	delete(m.result.Errors, f.ID)
	m.failed = ""
	for j := range m.fields {
		if t := &m.fields[j]; t.Follow != nil && t.Follow.ID == f.ID && !t.edited {
			t.input.SetValue(t.Follow.Prefix + m.value(*f))
		}
	}
}

func (m model) answers() map[string]string {
	out := map[string]string{}
	for _, f := range m.fields {
		if f.asks() && m.shown(f) {
			out[f.ID] = m.value(f)
		}
	}
	return out
}

func (m model) check() tea.Cmd {
	command, answers := m.command, m.answers()
	return func() tea.Msg {
		var r Result
		in, err := json.Marshal(answers)
		if err != nil {
			return checkedMsg{err: err}
		}
		out, err := command(in, "--check")
		if err == nil {
			err = json.Unmarshal(out, &r)
		}
		return checkedMsg{result: r, err: err}
	}
}

func (m model) Init() tea.Cmd { return textinput.Blink }

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.width, m.height = msg.Width, msg.Height
		for i := range m.fields {
			m.fields[i].input.SetWidth(max(m.width-m.labels()-7, 10))
		}
		m.review.Fit(m.changes(), m.room())
		return m, nil
	case checkedMsg:
		return m.checked(msg)
	case tea.KeyPressMsg:
		return m.key(keys.Plain(msg))
	case tea.PasteMsg:
		// copied with its line end, which would become a space
		msg.Content = strings.TrimRight(msg.Content, "\r\n")
		return m.pass(msg)
	}
	return m.pass(msg)
}

// pass hands the text field the cursor is on a paste, or its cursor's blinking
func (m model) pass(msg tea.Msg) (tea.Model, tea.Cmd) {
	if m.step == filling && m.cursor < len(m.fields) && m.fields[m.cursor].typed() {
		return m.typing(msg)
	}
	return m, nil
}

func (m model) typing(msg tea.Msg) (tea.Model, tea.Cmd) {
	f := &m.fields[m.cursor]
	was := f.input.Value()
	var cmd tea.Cmd
	f.input, cmd = f.input.Update(msg)
	if f.input.Value() != was {
		m.changed(m.cursor)
	}
	return m, cmd
}

func (m model) checked(msg checkedMsg) (tea.Model, tea.Cmd) {
	m.step, m.failed, m.result = filling, "", msg.result
	if msg.err != nil {
		m.failed = msg.err.Error()
		return m, m.focus()
	}
	if len(m.result.Errors) == 0 {
		m.step, m.review = reviewing, screen.NewReview(m.q.Actions)
		m.review.Fit(m.changes(), m.room())
		return m, nil
	}
	m.cursor = len(m.fields)
	for id, why := range m.result.Errors {
		if m.find(id) == nil {
			m.failed = why
		}
	}
	for i := len(m.fields) - 1; i >= 0; i-- {
		if m.fields[i].asks() && m.shown(m.fields[i]) && m.result.Errors[m.fields[i].ID] != "" {
			m.cursor = i
		}
	}
	return m, m.focus()
}

func (m model) key(k tea.KeyPressMsg) (tea.Model, tea.Cmd) {
	name := k.String()
	if name == "ctrl+c" {
		return m, tea.Quit
	}
	switch m.step {
	case picking:
		return m.keyPicking(name)
	case reviewing:
		return m.keyReviewing(name)
	case leaving:
		m.step = filling
		if name == "enter" || name == "y" {
			return m, tea.Quit
		}
		return m, m.focus()
	case checking:
		return m, nil
	}
	switch name {
	case "esc":
		if slices.ContainsFunc(m.fields, func(f field) bool { return f.edited }) {
			m.step = leaving
			return m, m.focus()
		}
		return m, tea.Quit
	case "up", "shift+tab":
		return m, m.move(-1)
	case "down", "tab":
		return m, m.move(1)
	}
	if m.cursor >= len(m.fields) {
		if name == "enter" {
			m.step, m.failed = checking, ""
			return m, m.check()
		}
		return m, nil
	}
	f := &m.fields[m.cursor]
	switch f.Type {
	case "choice":
		if name == "enter" || name == "space" || name == "right" {
			m.step = picking
			m.option = max(0, slices.IndexFunc(m.options(*f), func(o Option) bool { return o.Value == m.value(*f) }))
		}
	case "tick":
		switch name {
		case "enter":
			return m, m.move(1)
		case "space", "x":
			f.Value = map[bool]string{true: "false", false: "true"}[f.Value == "true"]
			m.changed(m.cursor)
		}
	default:
		if name == "enter" {
			return m, m.move(1)
		}
		return m.typing(k)
	}
	return m, nil
}

func (m model) keyPicking(name string) (tea.Model, tea.Cmd) {
	f := &m.fields[m.cursor]
	options := m.options(*f)
	switch name {
	case "up", "k":
		m.option = max(0, m.option-1)
	case "down", "j":
		m.option = min(len(options)-1, m.option+1)
	case "home":
		m.option = 0
	case "end":
		m.option = len(options) - 1
	case "esc", "left":
		m.step = filling
	case "enter", "space":
		if v := options[m.option].Value; v != m.value(*f) {
			f.Value = v
			m.changed(m.cursor)
		}
		m.step = filling
	}
	return m, nil
}

func (m model) keyReviewing(name string) (tea.Model, tea.Cmd) {
	picked, back := m.review.Key(name)
	if back {
		m.step = filling
		return m, m.focus()
	}
	if picked == nil {
		return m, nil
	}
	answers := m.answers()
	answers["action"] = picked.Value
	m.answer, _ = json.Marshal(answers)
	return m, tea.Quit
}

// labels is how wide the column of labels is; a narrow window has to have room for the answer too
func (m model) labels() int {
	w := 0
	for _, f := range m.fields {
		if f.asks() && f.Type != "tick" {
			w = max(w, ansi.StringWidth(f.Label))
		}
	}
	return min(w, 36, max(m.width-26, 10))
}

func (m model) row(i, labels int) []string {
	f := m.fields[i]
	at := i == m.cursor
	switch f.Type {
	case "heading":
		return []string{"", "  " + style.Label(f.Label)}
	case "note":
		return m.wrapped(f.Label, 4, style.MutedS.Render)
	}
	label := screen.Pad(style.Fit(f.Label, labels), labels)
	if at {
		label = style.Bold.Render(label)
	}
	line := "  " + screen.Mark(at)
	var below []string
	switch f.Type {
	case "tick":
		box := "[ ] "
		if f.Value == "true" {
			box = style.OKS.Render("[x]") + " "
		}
		text := f.Label
		if at {
			text = style.Bold.Render(text)
		}
		line += box + text
	case "choice":
		value := m.value(f)
		shown := value
		for j, o := range m.options(f) {
			if o.Value == value {
				shown = o.Label
			}
			if !at || m.step != picking {
				continue
			}
			text := o.Label
			help := ""
			if o.Help != "" {
				help = "  " + o.Help
			}
			if j == m.option {
				text = style.Select(screen.Mark(true) + text + help)
			} else {
				text += style.MutedS.Render(help)
				text = "  " + text
			}
			below = append(below, strings.Repeat(" ", 8)+text)
		}
		line += label + "  " + shown
	default:
		line += label + "  " + f.input.View()
	}
	if why := m.result.Errors[f.ID]; why != "" {
		below = append(below, m.wrapped(style.G.Unverified+" "+why, 6, style.ErrorS.Render)...)
	} else if at && f.Help != "" && m.step != picking {
		below = append(below, m.wrapped(f.Help, 6, style.FaintS.Render)...)
	}
	return append([]string{line}, below...)
}

func (m model) wrapped(s string, indent int, render func(...string) string) []string {
	return screen.Wrapped(s, m.width, indent, render)
}

func (m model) formLines() ([]string, int) {
	var out []string
	at := 0
	for _, n := range m.q.Notes {
		out = append(out, m.wrapped(n, 2, style.MutedS.Render)...)
	}
	if len(m.q.Notes) > 0 {
		out = append(out, "")
	}
	labels := m.labels()
	for i, f := range m.fields {
		if !m.shown(f) || f.Type == "heading" && m.bare(i) {
			continue
		}
		if i == m.cursor {
			at = len(out)
			if m.step == picking {
				at += m.option + 1
			}
		}
		out = append(out, m.row(i, labels)...)
	}
	if m.cursor == len(m.fields) {
		at = len(out) + 1
	}
	out = append(out, "", screen.Button(m.cursor == len(m.fields), "Review the changes", "nothing is saved yet"))
	if m.failed != "" {
		out = append(out, m.wrapped(style.G.Unverified+" "+m.failed, 4, style.ErrorS.Render)...)
		at = len(out) - 1
	}
	return out, at
}

// changes is what the review shows
func (m model) changes() []string {
	out := []string{""}
	name, from := 0, 0
	for _, c := range m.result.Changes {
		name, from = max(name, ansi.StringWidth(c.Name)), max(from, ansi.StringWidth(c.From))
	}
	for _, c := range m.result.Changes {
		line := "  " + style.MutedS.Render(screen.Pad(c.Name, name)) + "  "
		if from > 0 {
			line += screen.Pad(c.From, min(from, 30)) + " " + style.FaintS.Render(style.G.Arrow) + " "
		}
		if ansi.StringWidth(line+c.To) < m.width {
			out = append(out, line+style.Bold.Render(c.To))
			continue
		}
		out = append(out, line)
		out = append(out, m.wrapped(c.To, name+4, style.Bold.Render)...)
	}
	if len(m.result.Changes) == 0 {
		out = append(out, "  Nothing changes.")
	}
	for _, n := range m.result.Notes {
		out = append(out, "")
		out = append(out, m.wrapped(style.G.Unverified+" "+n, 2, style.WarnS.Render)...)
	}
	return out
}

func (m model) footer() string {
	switch m.step {
	case leaving:
		return style.WarnS.Render("Leave without saving?") + "  " + style.Keys(m.width-24, "enter", "leave", "esc", "stay")
	case checking:
		return style.MutedS.Render("checking…")
	case picking:
		return style.Keys(m.width, "↑↓", "move", "enter", "pick", "esc", "keep it")
	case reviewing:
		return m.review.Footer(m.width)
	}
	do := []string{"enter", "next"}
	switch {
	case m.cursor >= len(m.fields):
		do = []string{"enter", "review"}
	case m.fields[m.cursor].Type == "choice":
		do = []string{"enter", "change"}
	case m.fields[m.cursor].Type == "tick":
		do = []string{"space", "tick"}
	}
	return style.Keys(m.width, append([]string{"↑↓", "move"}, append(do, "esc", "leave")...)...)
}

// room is how many lines there are between the header, which takes two, and the footer
func (m model) room() int { return max(m.height-3, 1) }

func (m model) View() tea.View {
	title := m.q.Title
	var body []string
	if m.step == reviewing {
		title += " · review"
		body = m.review.View(m.room())
	} else {
		lines, at := m.formLines()
		body = screen.Around(lines, at, m.room())
	}
	out := append(style.Header(m.width, title, m.release), body...)
	return screen.View(append(out, m.footer()), m.width)
}

// Run asks the command for its questions, shows them, and hands it the answers.
func Run(argv []string, release string) error {
	command := screen.NewCommand(argv)
	out, err := command(nil, "--form")
	if err != nil {
		return err
	}
	var q Questions
	if err := json.Unmarshal(out, &q); err != nil {
		return fmt.Errorf("couldn't read the questions: %w", err)
	}
	last, err := screen.Run(newModel(q, release, command))
	if err != nil {
		return err
	}
	if m, ok := last.(model); ok && m.answer != nil {
		return screen.Answer(m.answer)
	}
	return nil
}
