//go:build linux

package linux

import (
	"github.com/TxJson/sand-cli/internal/core/platform"
	"github.com/TxJson/sand-cli/internal/drivers/posix"
)

// New returns the Linux driver.
func New() platform.Driver {
	return platform.Driver{Name: "linux", HandOff: posix.HandOff}
}
