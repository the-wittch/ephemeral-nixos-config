package explorer

import (
	"errors"
	"os"
	"strings"
	"testing"

	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/ansi"

	"ephemeral/internal/style"
)

func dir(p, class string) entry {
	return entry{Path: p, Exists: "yes", Type: strp("directory"), Classification: class, OwnClassification: class,
		Mechanism: "how " + p, BackupCoverage: "not-configured"}
}

func file(p, class string) entry {
	e := dir(p, class)
	e.Type = strp("file")
	return e
}

// a machine with a kept /home and /var/lib/bluetooth, and a /var/lib/libvirt that isn't set up
var tree = map[string][]entry{
	"/":        {dir("/", "mixed"), dir("/home", "persistent"), dir("/tmp", "ephemeral"), dir("/var", "mixed"), file("/odd\nname", "ephemeral")},
	"/var":     {dir("/var", "mixed"), dir("/var/lib", "mixed")},
	"/var/lib": {dir("/var/lib", "mixed"), dir("/var/lib/bluetooth", "persistent"), dir("/var/lib/libvirt", "unverified"), dir("/var/lib/lastlog", "ephemeral")},
	"/home":    {dir("/home", "persistent")},
	"/tmp":     {dir("/tmp", "ephemeral")},
}

// where the engine finds what's typed: /tmp/jump is a link to /var/lib/bluetooth
var links = map[string]string{"/tmp/jump/..": "/var/lib"}

func fakeLoader(t *testing.T, asked *[]string) loader {
	return func(d string) (report, error) {
		*asked = append(*asked, d)
		typed := strings.HasPrefix(d, "//") // from g, which puts a / in front
		d = strings.Replace(d, "//", "/", 1)
		if to, ok := links[d]; ok {
			d = to
		}
		es, ok := tree[d]
		if !ok && (!typed || d == "/broken") {
			return report{}, errors.New("no such folder " + d)
		} else if !ok {
			// as the engine has a path that's missing, or whose way there it can't follow
			e := entry{Path: d, Exists: "no", Classification: "ephemeral"}
			if strings.Contains(d, "/..") {
				e = entry{Path: d, Exists: "unknown", Classification: "unknown", Mechanism: "/lost doesn't exist"}
			}
			es = []entry{e}
		}
		return report{Version: 1, Paths: es}, nil
	}
}

// run feeds keys to the model, carrying out the reads it asks for along the way
func run(t *testing.T, m model, cmd tea.Cmd, keys ...string) model {
	t.Helper()
	settle := func() {
		for cmd != nil {
			msg := cmd()
			var next tea.Model
			next, cmd = m.Update(msg)
			m = next.(model)
		}
	}
	settle()
	for _, k := range keys {
		var msg tea.KeyPressMsg
		switch k {
		case "up", "down", "left", "right", "enter", "esc", "tab", "backspace", " ":
			msg = tea.KeyPressMsg{Code: map[string]rune{"up": tea.KeyUp, "down": tea.KeyDown, "left": tea.KeyLeft,
				"right": tea.KeyRight, "enter": tea.KeyEnter, "esc": tea.KeyEscape, "tab": tea.KeyTab,
				"backspace": tea.KeyBackspace, " ": tea.KeySpace}[k]}
			if k == " " {
				msg.Text = k
			}
		default:
			msg = tea.KeyPressMsg{Code: tea.KeyExtended, Text: k}
		}
		var next tea.Model
		next, cmd = m.Update(msg)
		m = next.(model)
		settle()
	}
	return m
}

func start(t *testing.T, w, h int) (model, *[]string) {
	t.Setenv("EPHEMERAL_CONSOLE_GLYPHS", "")
	t.Setenv("TERM", "xterm-256color")
	style.G = style.Pick()
	asked := &[]string{}
	m := newModel(fakeLoader(t, asked))
	next, _ := m.Update(tea.WindowSizeMsg{Width: w, Height: h})
	m = next.(model)
	return run(t, m, m.Init()), asked
}

func names(m model) []string {
	var out []string
	for _, r := range m.rows() {
		out = append(out, r.n.entry.Path)
	}
	return out
}

func TestOpensTheRootAndShowsWhatsInIt(t *testing.T) {
	m, asked := start(t, 120, 30)
	if got := strings.Join(*asked, ","); got != "/" {
		t.Fatalf("asked for %s, want only /", got)
	}
	if got := strings.Join(names(m), ","); got != "/,/home,/tmp,/var,/odd\nname" {
		t.Fatalf("rows %q", got)
	}
	if m.root.entry.Classification != "mixed" {
		t.Fatalf("the root's entry wasn't taken from the engine: %s", m.root.entry.Classification)
	}
}

func TestExpandingReadsAFolderOnceAndCollapsing(t *testing.T) {
	m, asked := start(t, 120, 30)
	m = run(t, m, nil, "down", "down", "down", "right") // /var
	if !strings.Contains(strings.Join(names(m), ","), "/var/lib") {
		t.Fatalf("/var didn't open: %v", names(m))
	}
	m = run(t, m, nil, "left", "right")
	if n := strings.Count(strings.Join(*asked, ","), "/var"); n != 1 {
		t.Fatalf("/var was read %d times, want once: %v", n, *asked)
	}
	m = run(t, m, nil, "right", "right") // into /var/lib, which opens
	if !strings.Contains(strings.Join(names(m), ","), "/var/lib/bluetooth") {
		t.Fatalf("/var/lib didn't open: %v", names(m))
	}
	m = run(t, m, nil, "left", "left")
	if m.selected().entry.Path != "/var" {
		t.Fatalf("left from a closed folder should go to its parent, at %s", m.selected().entry.Path)
	}
}

func TestFilterKeepsTheFoldersThatLeadToAMatch(t *testing.T) {
	m, _ := start(t, 120, 30)
	m = run(t, m, nil, "g", "backspace", "/var/lib", "enter")
	for m.filter != 5 { // unverified
		m = run(t, m, nil, "f")
	}
	if got := strings.Join(names(m), ","); got != "/,/var,/var/lib,/var/lib/libvirt" {
		t.Fatalf("filtered rows %q", got)
	}
	if !strings.Contains(m.View().Content, "only") {
		t.Fatalf("the header doesn't say a filter is on")
	}
}

func TestSearchMatchesNamesAndEscClearsIt(t *testing.T) {
	m, _ := start(t, 120, 30)
	m = run(t, m, nil, "/", "ho")
	if got := strings.Join(names(m), ","); got != "/,/home" {
		t.Fatalf("searching ho gave %q", got)
	}
	m = run(t, m, nil, "esc")
	if m.query != "" || len(names(m)) != 5 {
		t.Fatalf("esc didn't clear the search: %q %v", m.query, names(m))
	}
}

func TestGoToOpensEachFolderOnTheWay(t *testing.T) {
	m, asked := start(t, 120, 30)
	m = run(t, m, nil, "g")
	for range m.typed {
		m = run(t, m, nil, "backspace")
	}
	m = run(t, m, nil, "/var/lib/bluetooth", "enter")
	if got := m.selected().entry.Path; got != "/var/lib/bluetooth" {
		t.Fatalf("go to ended at %s; read %v", got, *asked)
	}
	m = run(t, m, nil, "g", "backspace", "x", "enter")
	if !strings.Contains(m.status, "isn't there") {
		t.Fatalf("going to a path that isn't there says nothing: %q", m.status)
	}
}

func TestGoToAsksTheEngineWhereAPathIs(t *testing.T) {
	m, _ := start(t, 120, 30)
	m = run(t, m, nil, "g", "backspace", "/tmp/jump/..", "enter")
	if got := m.selected().entry.Path; got != "/var/lib" {
		t.Fatalf("a .. after a link went to %s", got)
	}
	m = run(t, m, nil, "g")
	m.typed = ""
	m = run(t, m, nil, "/lost/../tmp", "enter")
	if got := m.selected().entry.Path; got != "/var/lib" || !strings.Contains(m.status, "can't tell where /lost/../tmp is: /lost doesn't exist") {
		t.Fatalf("a way that can't be followed went to %s, saying %q", got, m.status)
	}
	m = run(t, m, nil, "g")
	m.typed = ""
	m = run(t, m, nil, "/broken", "enter")
	if !strings.Contains(m.status, "no such folder") {
		t.Fatalf("a failed look says %q", m.status)
	}
}

func TestGoToBelowAFileStopsThere(t *testing.T) {
	m, _ := start(t, 120, 30)
	m.root.children = append(m.root.children, &node{entry: file("/notes", "ephemeral"), parent: m.root})
	m = run(t, m, nil, "g", "backspace", "/notes/x", "enter")
	if m.target != "" || !strings.Contains(m.status, "/notes isn't a folder") {
		t.Fatalf("still going to %q, saying %q", m.target, m.status)
	}
	m = run(t, m, nil, "home", "down", "down", "down", "right") // /var, which has to keep the cursor
	if got := m.selected().entry.Path; got != "/var" {
		t.Fatalf("opening /var moved the cursor to %s", got)
	}
}

func TestAFolderThatCantBeReadSaysWhy(t *testing.T) {
	m, _ := start(t, 120, 30)
	m.root.children = append(m.root.children, &node{entry: dir("/gone", "unknown"), parent: m.root})
	m = run(t, m, nil, "end", "right")
	if !strings.Contains(m.View().Content, "no such folder /gone") {
		t.Fatalf("the error isn't shown:\n%s", m.View().Content)
	}
}

func TestEveryLineFitsWideNarrowAndTiny(t *testing.T) {
	for _, size := range [][2]int{{140, 40}, {96, 24}, {60, 20}, {30, 8}} {
		m, _ := start(t, size[0], size[1])
		m = run(t, m, nil, "down", "down", "down", "right")
		for _, view := range []string{m.View().Content, run(t, m, nil, "tab").View().Content, run(t, m, nil, "?").View().Content} {
			lines := strings.Split(view, "\n")
			for _, l := range lines {
				if w := ansi.StringWidth(l); w > size[0] {
					t.Fatalf("at %dx%d a line is %d wide: %q", size[0], size[1], w, ansi.Strip(l))
				}
			}
		}
		if size[0] >= wideAt && !strings.Contains(m.View().Content, "AFTER A REBOOT") {
			t.Fatalf("at %d wide the details aren't beside the tree", size[0])
		}
	}
}

func TestResizingKeepsTheSelection(t *testing.T) {
	m, _ := start(t, 140, 40)
	m = run(t, m, nil, "down")
	next, _ := m.Update(tea.WindowSizeMsg{Width: 50, Height: 12})
	m = next.(model)
	if m.selected().entry.Path != "/home" || m.wide() {
		t.Fatalf("after shrinking: %s, wide %v", m.selected().entry.Path, m.wide())
	}
	if !strings.Contains(m.View().Content, "PERSISTENT") {
		t.Fatalf("the narrow view lost the selected path's class:\n%s", ansi.Strip(m.View().Content))
	}
}

func TestOddNamesCantMoveTheCursor(t *testing.T) {
	m, _ := start(t, 120, 30)
	if strings.Contains(m.View().Content, "odd\nname") || !strings.Contains(m.View().Content, "odd?name") {
		t.Fatalf("a newline in a name reached the screen")
	}
}

func TestHelpExplainsEveryClassAndClosesOnAnyKey(t *testing.T) {
	m, _ := start(t, 120, 40)
	m = run(t, m, nil, "?")
	v := m.View().Content
	for _, w := range []string{"PERSISTENT", "EPHEMERAL", "MIXED", "UNKNOWN", "UNVERIFIED", "quit"} {
		if !strings.Contains(v, w) {
			t.Fatalf("help leaves out %s", w)
		}
	}
	m = run(t, m, nil, "x")
	if m.help {
		t.Fatalf("help didn't close")
	}
}

func TestParsesTheEnginesJSONWithItsNulls(t *testing.T) {
	r, err := parseReport([]byte(`{"version": 1, "as_root": false, "truncated": true,
		"backup": {"configured": false, "last_result": null, "last_success": null},
		"paths": [{"path": "/x", "exists": "unknown", "type": null, "owner": null, "group": null, "mode": null,
		"link": null, "classification": "unknown", "own_classification": "unknown", "survives_reboot": null,
		"mechanism": "m", "backing": {"mount": null, "fs_type": null, "source": null, "subvolume": null},
		"declared": false, "declaration": null, "declared_in": [], "inside_declared": null, "verified": null,
		"kept_inside": [], "unknown_inside": false, "backup_coverage": "not-configured", "backup_reason": "r",
		"backup_via": "/x", "notes": ["n"]}]}`))
	if err != nil || !r.Truncated || len(r.Paths) != 1 || r.Paths[0].SurvivesReboot != nil {
		t.Fatalf("parsed %+v, %v", r, err)
	}
	if _, err := parseReport([]byte(`{"version": 2}`)); err == nil {
		t.Fatalf("a newer version was taken as version 1")
	}
}

func TestTheCursorShowsWithoutColour(t *testing.T) {
	m, _ := start(t, 120, 30)
	m = run(t, m, nil, "down")
	var marked []string
	for _, l := range strings.Split(ansi.Strip(m.View().Content), "\n") {
		if strings.HasPrefix(strings.TrimSpace(l), "›") {
			marked = append(marked, l)
		}
	}
	if len(marked) != 1 || !strings.Contains(marked[0], "home/") {
		t.Fatalf("the rows with the cursor's mark: %q", marked)
	}
}

func TestTheHeaderNamesTheScreenAndTheRelease(t *testing.T) {
	asked := &[]string{}
	load := func(d string) (report, error) {
		r, err := fakeLoader(t, asked)(d)
		r.AsRoot = true
		r.System.ConfigRelease = "v5.1.0"
		return r, err
	}
	m := newModel(load)
	next, _ := m.Update(tea.WindowSizeMsg{Width: 120, Height: 30})
	m = run(t, next.(model), next.(model).Init())
	head := strings.Split(ansi.Strip(m.View().Content), "\n")[0]
	if !strings.HasPrefix(head, "EPHEMERAL NIX / PERSISTENCE") || !strings.HasSuffix(head, "v5.1.0") {
		t.Fatalf("header %q", head)
	}
}

func TestAnOlderDoctorSaysSoInOneLine(t *testing.T) {
	dir := t.TempDir()
	old := dir + "/ephemeral-doctor"
	// what a doctor from before 5.1.0 does with persistence: its usage, many lines, and exit 2
	script := "#!/bin/sh\nprintf 'ephemeral-doctor [kept | lost | audit]\\n\\nWith nothing: check\\n' >&2\nexit 2\n"
	if err := os.WriteFile(old, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	m := newModel(engineLoader(old))
	next, _ := m.Update(tea.WindowSizeMsg{Width: 120, Height: 20})
	m = run(t, next.(model), next.(model).Init())
	v := ansi.Strip(m.View().Content)
	if !strings.Contains(v, "older than config 5.1.0") || strings.Contains(v, "With nothing") {
		t.Fatalf("the view:\n%s", v)
	}
	if lines := strings.Split(m.View().Content, "\n"); len(lines) > 20 || !strings.HasPrefix(ansi.Strip(lines[0]), "EPHEMERAL NIX") {
		t.Fatalf("the error pushed the header off: %d lines, first %q", len(lines), ansi.Strip(lines[0]))
	}
}

func TestAnErrorWithNewlinesStaysOneLine(t *testing.T) {
	m, _ := start(t, 120, 20)
	m.root.children = append(m.root.children, &node{entry: dir("/gone", "unknown"), parent: m.root})
	m = run(t, m, nil, "end", "right")
	gone := m.selected()
	gone.err = "first\nsecond\nthird"
	if lines := strings.Split(m.View().Content, "\n"); len(lines) > 20 || !strings.HasPrefix(ansi.Strip(lines[0]), "EPHEMERAL NIX") {
		t.Fatalf("%d lines, first %q", len(lines), ansi.Strip(lines[0]))
	}
}

func TestAFolderNeverReadShowsOnlyWhy(t *testing.T) {
	asked := &[]string{}
	broken := func(d string) (report, error) {
		*asked = append(*asked, d)
		return report{}, errors.New("this machine's ephemeral-doctor is older than config 5.1.0")
	}
	m := newModel(broken)
	next, _ := m.Update(tea.WindowSizeMsg{Width: 120, Height: 20})
	m = next.(model)
	if v := ansi.Strip(m.View().Content); !strings.Contains(v, "reading…") || strings.Contains(v, "CLASS") {
		t.Fatalf("before the first read:\n%s", v)
	}
	m = run(t, m, m.Init())
	v := ansi.Strip(m.View().Content)
	for _, made := range []string{"CLASS", "EXISTS", "needs sudo", "? (?)", "BACKUPS"} {
		if strings.Contains(v, made) {
			t.Fatalf("it shows %q for a folder it never read:\n%s", made, v)
		}
	}
	if !strings.Contains(v, "COULDN'T READ") {
		t.Fatalf("it doesn't say why:\n%s", v)
	}
}

func TestPasteGoesInTheFieldBeingTyped(t *testing.T) {
	m, _ := start(t, 120, 30)
	paste := func(m model, s string) model {
		next, _ := m.Update(tea.PasteMsg{Content: s})
		return next.(model)
	}
	// nothing is being typed, so it isn't taken for keys either
	if m = paste(m, "q"); m.typed != "" || m.mode != browsing {
		t.Fatalf("typed %q", m.typed)
	}
	m = paste(run(t, m, nil, "/"), "home")
	if got := strings.Join(names(m), ","); got != "/,/home" {
		t.Fatalf("searching for what was pasted shows %q", got)
	}
	m = run(t, m, nil, "esc", "g")
	m.typed = ""
	m = run(t, paste(m, "/var/lib"), nil, "enter")
	if m.selected().entry.Path != "/var/lib" {
		t.Fatalf("g went to %s", m.selected().entry.Path)
	}
}
