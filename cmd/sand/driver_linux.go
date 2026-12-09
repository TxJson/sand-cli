//go:build linux

package main

import (
	"github.com/TxJson/sand-cli/internal/core/platform"
	"github.com/TxJson/sand-cli/internal/drivers/linux"
)

func newDriver() platform.Driver {
	return linux.New()
}
