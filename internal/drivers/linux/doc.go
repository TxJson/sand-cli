//go:build linux

// Package linux is the OS driver for running sand on Linux, WSL2 included. It is the only
// driver compiled into a Linux binary (cmd/sand/driver_linux.go).
//
// To add a driver for another OS:
//  1. Create internal/drivers/<os>/ with the standard files, as the contract grows: doc.go,
//     driver.go (New() returning a complete platform.Driver, the package's only export),
//     host.go, paths.go, secrets*.go, ssh.go, editors.go, install/, driver_test.go. Every file
//     starts with //go:build <os>. Reuse internal/drivers/posix on Unix-like systems.
//  2. Make driver_test.go call platformtest.Run, and make it pass.
//  3. Add cmd/sand/driver_<os>.go returning <os>.New(), and exclude that GOOS in
//     cmd/sand/driver_unsupported.go.
//  4. Add the OS to scripts/go-build.sh and to the driver check in scripts/go-checks.sh.
package linux
