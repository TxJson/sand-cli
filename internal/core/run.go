package core

import (
	"fmt"
	"os"

	"github.com/TxJson/sand-cli/internal/core/platform"
)

// Run runs one sand command and returns its exit status.
//
// Go migration phase 0: no command is ported yet, so every command goes to the bundled
// bash version through the driver's hand-off.
func Run(d platform.Driver, args []string) int {
	if err := d.Validate(); err != nil {
		fmt.Fprintf(os.Stderr, "✗ sand: the %q driver is incomplete: %v\n", d.Name, err)
		return 1
	}
	if err := d.HandOff(args); err != nil {
		fmt.Fprintf(os.Stderr, "✗ %v\n", err)
		return 1
	}
	return 0 // a real hand-off never returns here: the bash version replaced this process
}
