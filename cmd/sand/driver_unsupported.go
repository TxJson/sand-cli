//go:build !linux

package main

// No OS driver for this GOOS yet: add internal/drivers/<os> (passing platformtest.Run) and
// cmd/sand/driver_<os>.go, exclude the GOOS here, and add it to scripts/go-*.sh.
var _ = sandHasNoDriverForThisOS
