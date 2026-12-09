package core

import (
	"errors"
	"slices"
	"testing"

	"github.com/TxJson/sand-cli/internal/core/platform"
)

func TestRunPassesEveryCommandToBash(t *testing.T) {
	var bashGot []string
	d := platform.Driver{
		OS: "test",
		ExecBash: func(args []string) error {
			bashGot = args
			return nil
		},
	}

	if code := Run(d, []string{"up", "-n", "box"}); code != 0 {
		t.Fatalf("exit %d, want 0", code)
	}

	if want := []string{"up", "-n", "box"}; !slices.Equal(bashGot, want) {
		t.Fatalf("bash got %q, want %q", bashGot, want)
	}
}

func TestRunFailsWhenBashCantStart(t *testing.T) {
	d := platform.Driver{
		OS:       "test",
		ExecBash: func([]string) error { return errors.New("no bash") },
	}

	if code := Run(d, nil); code != 1 {
		t.Fatalf("exit %d, want 1", code)
	}
}

func TestRunRefusesAnIncompleteDriver(t *testing.T) {
	if code := Run(platform.Driver{}, nil); code != 1 {
		t.Fatalf("exit %d, want 1", code)
	}
}
