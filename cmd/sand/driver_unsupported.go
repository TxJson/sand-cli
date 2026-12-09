//go:build !linux

package main

// sand has no OS driver for this GOOS yet, so the build stops here on purpose.
// To add one: write internal/drivers/<os> (steps in internal/drivers/linux/doc.go), add
// cmd/sand/driver_<os>.go, and exclude that GOOS from this file's build constraint.
var _ = sandHasNoDriverForThisOS
