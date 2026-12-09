//go:build unix

package posix

import (
	"os"
	"path/filepath"
	"testing"
)

func TestFindBash(t *testing.T) {
	tests := []struct {
		name     string
		files    []string
		binary   string
		wantBash string
	}{
		{
			name:     "checkout, binary in build/",
			files:    []string{"build/sand", "bin/sand"},
			binary:   "build/sand",
			wantBash: "bin/sand",
		},
		{
			name:     "release, binary at bin/sand",
			files:    []string{"bin/sand", "libexec/sand"},
			binary:   "bin/sand",
			wantBash: "libexec/sand",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			createFiles(t, root, tc.files...)

			got, err := findBash(filepath.Join(root, tc.binary))
			if err != nil {
				t.Fatal(err)
			}

			assertSameFile(t, got, filepath.Join(root, tc.wantBash))
		})
	}
}

func TestFindBashFails(t *testing.T) {
	tests := []struct {
		name   string
		files  []string
		binary string
	}{
		{
			name:   "only the binary itself",
			files:  []string{"bin/sand"},
			binary: "bin/sand",
		},
		{
			name:   "nothing installed",
			files:  []string{"build/sand"},
			binary: "build/sand",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			createFiles(t, root, tc.files...)

			if got, err := findBash(filepath.Join(root, tc.binary)); err == nil {
				t.Fatalf("found %s, want an error", got)
			}
		})
	}
}

func TestFindBashThroughTheDevInstallSymlink(t *testing.T) {
	root := t.TempDir()
	createFiles(t, root, "checkout/build/sand", "checkout/bin/sand")

	link := filepath.Join(root, "local-bin-sand")
	if err := os.Symlink(filepath.Join(root, "checkout/build/sand"), link); err != nil {
		t.Fatal(err)
	}

	got, err := findBash(link)
	if err != nil {
		t.Fatal(err)
	}

	assertSameFile(t, got, filepath.Join(root, "checkout/bin/sand"))
}

func createFiles(t *testing.T, root string, paths ...string) {
	t.Helper()

	for _, p := range paths {
		path := filepath.Join(root, p)

		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}

		if err := os.WriteFile(path, nil, 0o755); err != nil {
			t.Fatal(err)
		}
	}
}

func assertSameFile(t *testing.T, got, want string) {
	t.Helper()

	gotTarget, err := filepath.EvalSymlinks(got)
	if err != nil {
		t.Fatal(err)
	}

	if gotTarget != want {
		t.Fatalf("got %s, want %s", gotTarget, want)
	}
}
