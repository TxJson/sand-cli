// Package containers is the container-adapters layer: the only way from the core to a
// container tool (core → containers → adapter → SDK). Its types, pipeline and registry
// arrive in phase 1 of the Go migration (issue #10). Every adapter follows the same contract.
//
// To add an adapter for a container tool:
//  1. Create internal/containers/<tool>/ with the standard files: doc.go, adapter.go (type
//     Adapter, plus `var _ containers.Adapter = (*Adapter)(nil)`), info.go (Info: name and
//     Caps), register.go (init: containers.Register(info, New)), connect.go, errors.go (the
//     tool's errors mapped to the containers sentinels), one file per operation group, and
//     adapter_test.go.
//  2. Make adapter_test.go call containerstest.Run, and make it pass.
//  3. Import the package from each OS driver that should offer it.
//
// Only internal/containers/<tool> may import that tool's SDK (depguard, .golangci.yml).
package containers
