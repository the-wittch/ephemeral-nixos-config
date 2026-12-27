package keys

import (
	"testing"

	tea "charm.land/bubbletea/v2"
)

func TestKeysAreTheOnesTheyAlwaysWere(t *testing.T) {
	for want, keys := range map[string][]tea.KeyPressMsg{
		"enter": {
			{Code: tea.KeyEnter}, {Code: tea.KeyEnter, Mod: tea.ModShift}, {Code: tea.KeyEnter, Mod: tea.ModCtrl},
			{Code: tea.KeyKpEnter}, {Code: 'm', Mod: tea.ModCtrl}, {Code: tea.KeyEnter, Mod: tea.ModCapsLock},
		},
		"tab":       {{Code: tea.KeyTab}, {Code: 'i', Mod: tea.ModCtrl}, {Code: tea.KeyTab, Mod: tea.ModNumLock}},
		"shift+tab": {{Code: tea.KeyTab, Mod: tea.ModShift}},
		"esc":       {{Code: tea.KeyEscape}, {Code: '[', Mod: tea.ModCtrl}},
		"backspace": {{Code: tea.KeyBackspace}, {Code: tea.KeyBackspace, Mod: tea.ModShift}},
		"space":     {{Code: tea.KeySpace, Text: " "}, {Code: tea.KeySpace, Mod: tea.ModShift, Text: " "}},
		"ctrl+c":    {{Code: 'c', Mod: tea.ModCtrl}, {Code: 'c', Mod: tea.ModCtrl | tea.ModShift}, {Code: 'c', Mod: tea.ModCtrl | tea.ModCapsLock}},
		"alt+enter": {{Code: tea.KeyEnter, Mod: tea.ModAlt}},
		"Q":         {{Code: 'q', ShiftedCode: 'Q', Mod: tea.ModShift, Text: "Q"}},
	} {
		for _, k := range keys {
			if got := Plain(k).String(); got != want {
				t.Errorf("%#v is %q, want %q", k, got, want)
			}
		}
	}
}
