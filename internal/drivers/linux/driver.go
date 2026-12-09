//go:build linux

package linux

import (
	"github.com/TxJson/sand-cli/internal/core/platform"
	"github.com/TxJson/sand-cli/internal/drivers/posix"
)

func New() platform.Driver {
	return platform.Driver{
		OS:       "linux",
		ExecBash: posix.ExecBash,
	}
}
