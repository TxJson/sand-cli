//go:build unix

package posix

import (
	"os"
	"path/filepath"
	"testing"
)

func touch(t *testing.T, root string, paths ...string) {
	t.Helper()
	for _, p := range paths {
		p = filepath.Join(root, p)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, nil, 0o755); err != nil {
			t.Fatal(err)
		}
	}
}

func TestFindBash(t *testing.T) {
	for _, tc := range []struct {
		name, exe string
		files     []string
		want      string // relative to the root, "" = error
	}{
		{"checkout: binary in build/", "build/sand", []string{"build/sand", "bin/sand"}, "bin/sand"},
		{"release: binary at bin/sand", "bin/sand", []string{"bin/sand", "libexec/sand"}, "libexec/sand"},
		{"never itself", "bin/sand", []string{"bin/sand"}, ""},
		{"nothing installed", "build/sand", []string{"build/sand"}, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			touch(t, root, tc.files...)
			got, err := findBash(filepath.Join(root, tc.exe))
			if tc.want == "" {
				if err == nil {
					t.Fatalf("got %s, want an error", got)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if real, _ := filepath.EvalSymlinks(got); real != filepath.Join(root, tc.want) {
				t.Fatalf("got %s, want %s", real, tc.want)
			}
		})
	}
}

func TestFindBashThroughASymlink(t *testing.T) { // make dev-install links ~/.local/bin/sand to build/sand
	root := t.TempDir()
	touch(t, root, "checkout/build/sand", "checkout/bin/sand")
	link := filepath.Join(root, "local-bin-sand")
	if err := os.Symlink(filepath.Join(root, "checkout/build/sand"), link); err != nil {
		t.Fatal(err)
	}
	got, err := findBash(link)
	if err != nil {
		t.Fatal(err)
	}
	if real, _ := filepath.EvalSymlinks(got); real != filepath.Join(root, "checkout/bin/sand") {
		t.Fatalf("got %s", real)
	}
}
