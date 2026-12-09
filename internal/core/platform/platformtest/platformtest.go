// Package platformtest is the conformance suite every OS driver must pass: call Run from the
// driver's driver_test.go. Cases are added phase by phase, with the parts of the contract
// they check.
package platformtest

import (
	"testing"

	"github.com/TxJson/sand-cli/internal/core/platform"
)

// Run checks d against the driver contract.
func Run(t *testing.T, d platform.Driver) {
	t.Helper()
	t.Run("Validate", func(t *testing.T) {
		if err := d.Validate(); err != nil {
			t.Fatalf("driver %q: %v", d.Name, err)
		}
	})
	// HandOff replaces the test process, so it's checked from outside: cli.bats against the binary.
}
