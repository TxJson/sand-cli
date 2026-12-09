package platformtest

import (
	"testing"

	"github.com/TxJson/sand-cli/internal/core/platform"
)

func Run(t *testing.T, d platform.Driver) {
	t.Helper()

	t.Run("Validate", func(t *testing.T) {
		if err := d.Validate(); err != nil {
			t.Fatalf("driver %q: %v", d.OS, err)
		}
	})

	// ExecBash would replace the test process, so tests/cli.bats checks it against the binary.
}
