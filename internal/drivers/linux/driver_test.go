//go:build linux

package linux

import (
	"testing"

	"github.com/TxJson/sand-cli/internal/core/platform/platformtest"
)

func TestConformance(t *testing.T) {
	platformtest.Run(t, New())
}
