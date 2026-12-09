//go:build unix

package posix

import (
	"fmt"
	"os"
	"path/filepath"
	"syscall"
)

var bashPathsNextToBinary = []string{
	"../libexec/sand", // release install, once the Go binary takes bin/sand's place (#16)
	"../bin/sand",     // checkout, binary in build/
}

// Exec rather than a child process, so bash keeps the terminal, the environment and its exit status.
func ExecBash(args []string) error {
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

func findBash(exe string) (string, error) {
	exe, err := filepath.EvalSymlinks(exe)
	if err != nil {
		return "", fmt.Errorf("sand: can't resolve its own binary: %w", err)
	}

	for _, rel := range bashPathsNextToBinary {
		path := filepath.Join(filepath.Dir(exe), rel)

		target, err := filepath.EvalSymlinks(path)
		if err != nil {
			continue
		}

		if target == exe {
			continue // exec'ing ourselves would loop forever
		}

		if info, err := os.Stat(target); err == nil && info.Mode().IsRegular() {
			return path, nil
		}
	}

	return "", fmt.Errorf("sand: the bundled bash version is missing (looked for %v next to %s): reinstall sand",
		bashPathsNextToBinary, exe)
}
