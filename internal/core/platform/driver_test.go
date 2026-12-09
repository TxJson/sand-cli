package platform

import (
	"strings"
	"testing"
)

func TestValidateListsEveryMissingPart(t *testing.T) {
	err := Driver{}.Validate()
	if err == nil || !strings.Contains(err.Error(), "no Name") || !strings.Contains(err.Error(), "no HandOff") {
		t.Fatalf("got %v, want both parts reported", err)
	}
	if err := (Driver{Name: "x", HandOff: func([]string) error { return nil }}).Validate(); err != nil {
		t.Fatalf("complete driver: %v", err)
	}
}
