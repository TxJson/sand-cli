// Package platform is the OS driver contract: what a driver for the OS sand runs on must
// provide. A driver package builds one with New() and hands it to core.Run, and every driver
// must pass platformtest.Run.
//
// The contract grows phase by phase as the core needs it (issue #8): a new part goes into
// Driver, Validate, platformtest and every driver in the same change.
package platform

import "errors"

// Driver is everything the core needs from the OS it runs on.
type Driver struct {
	// Name of the OS, e.g. "linux", for messages.
	Name string
	// HandOff runs the bundled bash version of sand with args, replacing this process, and
	// only returns on failure. Transitional: removed in phase 8, when bash is gone.
	HandOff func(args []string) error
}

// Validate reports every required part the driver is missing. core.Run calls it first.
func (d Driver) Validate() error {
	var errs []error
	if d.Name == "" {
		errs = append(errs, errors.New("no Name"))
	}
	if d.HandOff == nil {
		errs = append(errs, errors.New("no HandOff"))
	}
	return errors.Join(errs...)
}
