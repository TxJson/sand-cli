// Package core is sand itself, independent of the OS it runs on and of the container tool.
// OS drivers (internal/drivers/...) sit on top and call Run. The core never imports a driver,
// a container adapter or an SDK: depguard (.golangci.yml) and scripts/go-checks.sh enforce it.
package core
