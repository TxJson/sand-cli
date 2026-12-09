package core

import (
	"fmt"
	"os"

	"github.com/TxJson/sand-cli/internal/core/platform"
)

func Run(d platform.Driver, args []string) int {
	if err := d.Validate(); err != nil {
		fmt.Fprintf(os.Stderr, "✗ sand: the %q driver is incomplete: %v\n", d.OS, err)
		return 1
	}

	if err := d.ExecBash(args); err != nil {
		fmt.Fprintf(os.Stderr, "✗ %v\n", err)
		return 1
	}

	return 0
}
