// Command sand runs isolated Docker containers for AI coding agents, one per project.
// The OS driver is chosen at compile time: see driver_<os>.go.
package main

import (
	"os"

	"github.com/TxJson/sand-cli/internal/core"
)

func main() { os.Exit(core.Run(newDriver(), os.Args[1:])) }
