// Package style is how everything in ephemeral looks: the site's colours as terminal colours,
// the glyphs, and the pieces each screen is built from. No screen sets a colour of its own.
// The design is in DESIGN.md; tokens.json has where each value comes from.
package style

import (
	"image/color"
	"io"
	"os"
	"strconv"
	"strings"

	"charm.land/lipgloss/v2"
	"github.com/charmbracelet/colorprofile"
	"github.com/charmbracelet/x/ansi"
	"github.com/muesli/termenv"
)

// Profile is the colours the terminal gets, by termenv's rules. Bubble Tea has its own, but they
// also colour a vt220, start tmux info, and take only some values of NO_COLOR.
var Profile = terminalProfile()

func terminalProfile() colorprofile.Profile {
	switch termenv.EnvColorProfile() {
	case termenv.TrueColor:
		return colorprofile.TrueColor
	case termenv.ANSI256:
		return colorprofile.ANSI256
	case termenv.ANSI:
		return colorprofile.ANSI
	}
	return colorprofile.NoTTY
}

// Out is w without the styles the terminal doesn't get, for what's printed outside the screens;
// Bubble Tea does it for those.
func Out(w io.Writer) io.Writer { return &colorprofile.Writer{Forward: w, Profile: Profile} }

// Shades is one colour, for each number of colours a terminal has.
type Shades struct{ TrueColor, ANSI256, ANSI string }

func (s Shades) pick() color.Color {
	return lipgloss.Complete(Profile)(lipgloss.Color(s.ANSI), lipgloss.Color(s.ANSI256), lipgloss.Color(s.TrueColor))
}

// Token is a colour on a dark and on a light background. Lip Gloss has types like these two in
// its compat package, which asks the terminal for its background when it's imported.
type Token struct{ Dark, Light Shades }

// Color is the token on this terminal.
func (t Token) Color() color.Color {
	if darkBackground {
		return t.Dark.pick()
	}
	return t.Light.pick()
}

// a token: the site's value in true colour and a darker one for light terminals, the 256-colour
// slots for both, and the 16-colour one for the same hue, which the terminal picks the shade of
func token(dark, light, c256, light256, c16 string) Token {
	return Token{
		Dark:  Shades{TrueColor: dark, ANSI256: c256, ANSI: c16},
		Light: Shades{TrueColor: light, ANSI256: light256, ANSI: c16},
	}
}

var (
	Muted           = token("#9a97b3", "#625e7a", "103", "60", "8")
	Faint           = token("#817e9e", "#76738c", "244", "243", "8")
	Line            = token("#363349", "#d4d1e2", "237", "188", "8")
	SurfaceSelected = token("#24213a", "#e9e5f7", "236", "255", "0")
	BrandPrimary    = token("#c4a0fb", "#6f4bc0", "183", "61", "5")
	BrandSecondary  = token("#8cc8f2", "#2f6f9e", "117", "25", "4")
	BrandHighlight  = token("#7a7cf0", "#4d50c4", "105", "62", "4")
	Success         = token("#a6e3a1", "#2e7d32", "151", "28", "2")
	Warning         = token("#f0c27a", "#8a5d0f", "222", "94", "3")
	Critical        = token("#f0919b", "#b4323f", "210", "131", "1")
	Unknown         = Faint
)

// the wallpaper's gradient, for the wordmark
var gradient = []string{"#c084fc", "#a855f7", "#8b5cf6", "#6366f1", "#3b82f6", "#38bdf8"}

var (
	Bold     = lipgloss.NewStyle().Bold(true)
	MutedS   = lipgloss.NewStyle().Foreground(Muted.Color())
	FaintS   = lipgloss.NewStyle().Foreground(Faint.Color())
	LineS    = lipgloss.NewStyle().Foreground(Line.Color())
	KeyS     = lipgloss.NewStyle().Foreground(BrandPrimary.Color())
	Selected = lipgloss.NewStyle().Background(SurfaceSelected.Color()).Bold(true)
	ErrorS   = lipgloss.NewStyle().Foreground(Critical.Color())
	WarnS    = lipgloss.NewStyle().Foreground(Warning.Color())
	OKS      = lipgloss.NewStyle().Foreground(Success.Color())
)

// Glyphs: the Linux console's fonts lack most of the rich set, as the installer found
type Glyphs struct {
	Persistent, Ephemeral, Mixed, Unknown, Unverified string
	Open, Closed, Cursor, Arrow, Rule                 string
}

var rich = Glyphs{"●", "○", "◐", "?", "!", "▾ ", "▸ ", "›", "→", "─"}
var console = Glyphs{"■", "·", "+", "?", "!", "v ", "> ", ">", "->", "-"}

// Pick is the glyph set for the terminal TERM names.
func Pick() Glyphs {
	if os.Getenv("TERM") == "linux" || os.Getenv("EPHEMERAL_CONSOLE_GLYPHS") == "1" {
		return console
	}
	return rich
}

// G is the glyph set for this terminal.
var G = Pick()

type Class struct {
	Glyph, Word string
	Style       lipgloss.Style
}

// Classes are the persistence classes, each with its glyph, its word and its colour.
func Classes() map[string]Class {
	return map[string]Class{
		"persistent": {G.Persistent, "PERSISTENT", lipgloss.NewStyle().Foreground(BrandPrimary.Color())},
		"ephemeral":  {G.Ephemeral, "EPHEMERAL", lipgloss.NewStyle().Foreground(Muted.Color())},
		"mixed":      {G.Mixed, "MIXED", lipgloss.NewStyle().Foreground(BrandSecondary.Color())},
		"unknown":    {G.Unknown, "UNKNOWN", lipgloss.NewStyle().Foreground(Unknown.Color())},
		"unverified": {G.Unverified, "UNVERIFIED", lipgloss.NewStyle().Foreground(Critical.Color())},
	}
}

// Select is a line with the cursor on it. Lip Gloss ends every style in the line with a reset,
// which would end the background too, so it starts again after each.
func Select(line string) string {
	start, _, _ := strings.Cut(Selected.Render("x"), "x")
	return Selected.Render(strings.ReplaceAll(line, "\x1b[m", "\x1b[m"+start))
}

// Fit cuts a line, styled or not, to a width.
func Fit(s string, w int) string { return ansi.Truncate(s, max(w, 0), "…") }

// Label is the site's .label: uppercase and muted.
func Label(s string) string { return MutedS.Render(strings.ToUpper(s)) }

// Wordmark is EPHEMERAL NIX in the wallpaper's gradient, letter by letter.
func Wordmark() string {
	const word = "EPHEMERAL NIX"
	var b strings.Builder
	n := len(word) - 1
	for i, r := range word {
		c := gradient[i*(len(gradient)-1)/n]
		b.WriteString(lipgloss.NewStyle().Bold(true).Foreground(Shades{TrueColor: c, ANSI256: "183", ANSI: "5"}.pick()).Render(string(r)))
	}
	return b.String()
}

// Header is the wordmark, the screen, and something on the right such as the release, with a
// rule under it: two lines.
func Header(width int, screen, right string) []string {
	left := Wordmark() + MutedS.Render(" / ") + Label(screen)
	gap := width - ansi.StringWidth(left) - ansi.StringWidth(right)
	line := left
	if right != "" && gap >= 2 {
		line += strings.Repeat(" ", gap) + FaintS.Render(right)
	}
	return []string{Fit(line, width), LineS.Render(strings.Repeat(G.Rule, max(width, 0)))}
}

// Keys is the footer: each key in the brand colour, what it does muted, as many as fit.
func Keys(width int, pairs ...string) string {
	var parts []string
	used := 0
	for i := 0; i+1 < len(pairs); i += 2 {
		part := KeyS.Render(pairs[i]) + " " + MutedS.Render(pairs[i+1])
		w := ansi.StringWidth(part) + 2
		if used+w > width+2 {
			break
		}
		parts = append(parts, part)
		used += w
	}
	return strings.Join(parts, "  ")
}

// Field is one row of details: the name padded and muted, then the value.
func Field(name string, width int) string {
	return MutedS.Render(strings.ToUpper(name) + strings.Repeat(" ", max(1, width-len(name))))
}

// dark says whether the background is dark, from EPHEMERAL_THEME, or COLORFGBG as many terminals
// set it ("15;0": colour 15 on 0), or dark like the site when neither says
func dark(theme, colorfgbg string) bool {
	switch theme {
	case "light":
		return false
	case "dark":
		return true
	}
	parts := strings.Split(colorfgbg, ";")
	if n, err := strconv.Atoi(parts[len(parts)-1]); err == nil && colorfgbg != "" {
		// 0 to 6 and 8 are the dark ones of the 16
		return n < 7 || n == 8
	}
	return true
}

// Light or dark is decided from the environment, without asking the terminal (OSC 11): the Linux
// console doesn't answer.
var darkBackground = dark(os.Getenv("EPHEMERAL_THEME"), os.Getenv("COLORFGBG"))
