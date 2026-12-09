<!-- Thanks for contributing to sand! Tick what applies; delete what doesn't. -->

### Summary

<!-- One or two sentences: what changes for someone using sand. -->

### Testing

- [ ] `make check` passes
- [ ] `make test-bin` passes (if `cmd/` or `internal/` changed)
- [ ] `make e2e OS=<distro>` passes (if the image, firewall, VPN or container lifecycle changed)
- [ ] Tested by hand on: <!-- host, e.g. Fedora 43 / Ubuntu 24.04 / Windows + WSL2 -->

### Sandbox boundary

- [ ] Does not touch the firewall, VPN, mounts, volumes, bundles, installer or signing
- [ ] Touches one of the above, checked that nothing leaks or breaks: <!-- what you checked and how -->

### Before merging

- [ ] CHANGELOG.md updated under "Unreleased" (or no user-facing change)
- [ ] README / `--help` updated if a command, flag or behaviour changed
- [ ] Breaking changes (flags, exit codes or output) described in the summary, or none

### Notes

<!-- Linked issues (e.g. "Closes #12"), follow-ups, anything else reviewers should know. -->
