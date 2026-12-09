package platform

import "errors"

type Driver struct {
	OS       string
	ExecBash func(args []string) error
}

func (d Driver) Validate() error {
	var missing []error

	if d.OS == "" {
		missing = append(missing, errors.New("no OS"))
	}

	if d.ExecBash == nil {
		missing = append(missing, errors.New("no ExecBash"))
	}

	return errors.Join(missing...)
}
