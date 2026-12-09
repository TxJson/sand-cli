package core

import (
	"errors"
	"slices"
	"testing"

	"github.com/TxJson/sand-cli/internal/core/platform"
)

func TestRunHandsEveryCommandToTheDriver(t *testing.T) {
	var got []string
	d := platform.Driver{Name: "test", HandOff: func(args []string) error { got = args; return nil }}
	if code := Run(d, []string{"up", "-n", "box"}); code != 0 {
		t.Fatalf("exit %d, want 0", code)
	}
	if want := []string{"up", "-n", "box"}; !slices.Equal(got, want) {
		t.Fatalf("hand-off got %q, want %q", got, want)
	}
}

func TestRunFailsWhenTheHandOffFails(t *testing.T) {
	d := platform.Driver{Name: "test", HandOff: func([]string) error { return errors.New("no bash") }}
	if code := Run(d, nil); code != 1 {
		t.Fatalf("exit %d, want 1", code)
	}
}

func TestRunRefusesAnIncompleteDriver(t *testing.T) {
	if code := Run(platform.Driver{}, nil); code != 1 {
		t.Fatalf("exit %d, want 1", code)
	}
}
