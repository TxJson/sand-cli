package platform

import (
	"strings"
	"testing"
)

func TestValidateListsEveryMissingPart(t *testing.T) {
	err := Driver{}.Validate()

	if err == nil {
		t.Fatal("an empty driver passed")
	}

	for _, part := range []string{"no OS", "no ExecBash"} {
		if !strings.Contains(err.Error(), part) {
			t.Errorf("%q missing from %q", part, err)
		}
	}
}

func TestValidateAcceptsACompleteDriver(t *testing.T) {
	d := Driver{
		OS:       "test",
		ExecBash: func([]string) error { return nil },
	}

	if err := d.Validate(); err != nil {
		t.Fatal(err)
	}
}
