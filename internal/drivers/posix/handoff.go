//go:build unix

package posix

import (
	"fmt"
	"os"
	"path/filepath"
	"syscall"
)

// HandOff runs the bundled bash version of sand with args, replacing this process, so bash
// keeps the terminal, the environment and its own exit status. It only returns on failure.
func HandOff(args []string) error {
	exe, err := os.Executable()
	if err != nil {
		return fmt.Errorf("sand: can't find its own binary: %w", err)
	}
	script, err := findBash(exe)
	if err != nil {
		return err
	}
	err = syscall.Exec(script, append([]string{script}, args...), os.Environ())
	return fmt.Errorf("sand: can't start %s: %w", script, err)
}

// Where the bash version sits, relative to the directory of this binary.
var bashPaths = []string{
	"../libexec/sand", // release installs: from phase 7 the Go binary takes bin/sand's place
	"../bin/sand",     // a checkout, with the binary in build/ (make build, make dev-install)
}

func findBash(exe string) (string, error) {
	exe, err := filepath.EvalSymlinks(exe)
	if err != nil {
		return "", fmt.Errorf("sand: can't resolve its own binary: %w", err)
	}
	for _, rel := range bashPaths {
		p := filepath.Join(filepath.Dir(exe), rel)
		real, err := filepath.EvalSymlinks(p)
		if err != nil || real == exe { // missing, or this binary itself
			continue
		}
		if fi, err := os.Stat(real); err == nil && fi.Mode().IsRegular() {
			return p, nil
		}
	}
	return "", fmt.Errorf("sand: the bundled bash version is missing (looked for %v next to %s): reinstall sand", bashPaths, exe)
}
