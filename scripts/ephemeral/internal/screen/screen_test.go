package screen

import (
	"fmt"
	"io"
	"os"
	"slices"
	"strings"
	"syscall"
	"testing"

	tea "charm.land/bubbletea/v2"
)

func TestACommandGetsItsInputThroughAPipe(t *testing.T) {
	c := NewCommand([]string{"sh", "-c", `echo "$0 $*"; cat`, "one"})
	out, err := c([]byte("hunter2"), "--check")
	if err != nil || string(out) != "one --check\nhunter2" {
		t.Errorf("got %q, %v", out, err)
	}
	// the arguments of one call aren't there in the next
	if out, _ = c(nil, "--form"); string(out) != "one --form\n" {
		t.Errorf("then got %q", out)
	}
}

func TestWhatACommandSaysIsTheError(t *testing.T) {
	_, err := NewCommand([]string{"sh", "-c", "echo 'error: no flake there' >&2; exit 1"})(nil)
	if err == nil || err.Error() != "no flake there" {
		t.Errorf("got %v", err)
	}
	_, err = NewCommand([]string{"sh", "-c", "exit 3"})(nil, "--form")
	if err == nil || !strings.Contains(err.Error(), "--form didn't work") {
		t.Errorf("without a word: %v", err)
	}
}

func TestAroundKeepsTheLineInView(t *testing.T) {
	lines := strings.Split("abcdefghij", "")
	for at := range lines {
		got := Around(slices.Clone(lines), at, 3)
		if len(got) != 3 || !slices.Contains(got, lines[at]) {
			t.Errorf("around %d: %v", at, got)
		}
	}
	if got := Around(lines, 9, 20); len(got) != len(lines) {
		t.Errorf("%d of %d lines that fit", len(got), len(lines))
	}
}

func TestAReviewThatDoesntFitScrolls(t *testing.T) {
	var lines []string
	for i := range 40 {
		lines = append(lines, fmt.Sprintf("change %d.", i))
	}
	r := NewReview([]Action{{Value: "save", Label: "Save"}})
	r.Fit(lines, 12)
	seen := ""
	for range 10 {
		v := r.View(12)
		if s := strings.Join(v, "\n"); len(v) > 12 || !strings.Contains(s, "Save") || !strings.Contains(s, "Back") {
			t.Fatalf("the actions aren't there:\n%s", s)
		}
		seen += strings.Join(v, "\n")
		r.Key("pgdown")
	}
	for _, l := range lines {
		if !strings.Contains(seen, l) {
			t.Errorf("%s never came by", l)
		}
	}
	if picked, back := r.Key("enter"); back || picked != nil {
		t.Errorf("enter before anything else gives %v, %v", picked, back)
	}
	r.Key("down")
	if picked, back := r.Key("enter"); back || picked == nil || picked.Value != "save" {
		t.Errorf("enter gives %v, %v", picked, back)
	}
	r.Key("down")
	r.Key("down")
	if picked, back := r.Key("enter"); !back || picked != nil {
		t.Errorf("enter on Back gives %v, %v", picked, back)
	}
}

func TestAProgramToldToStopFails(t *testing.T) {
	in, out, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer in.Close()
	defer out.Close()
	options = append(options, tea.WithInput(in), tea.WithOutput(io.Discard))
	if _, err := Run(waits{}); err == nil || !strings.Contains(err.Error(), "SIGTERM") {
		t.Errorf("it ended with %v", err)
	}
}

// waits is a screen that gets a SIGTERM once it's there
type waits struct{}

func (waits) Init() tea.Cmd {
	return func() tea.Msg { _ = syscall.Kill(os.Getpid(), syscall.SIGTERM); return nil }
}
func (w waits) Update(tea.Msg) (tea.Model, tea.Cmd) { return w, nil }
func (waits) View() tea.View                        { return tea.NewView("") }
