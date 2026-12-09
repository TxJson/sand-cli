package main

import (
	"os"

	"github.com/TxJson/sand-cli/internal/core"
)

func main() {
	exitCode := core.Run(newDriver(), os.Args[1:])
	os.Exit(exitCode)
}
