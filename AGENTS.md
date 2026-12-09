# AGENTS.md

Notes for AI coding agents working on sand-cli. Humans write, read and review this code, so
everything here serves one goal: changes a person can understand quickly and trust.

`README.md` is the user-facing overview. This file covers how to work on the code.

## What sand is

A CLI that runs AI coding agents in sandboxed Docker containers, one per project. The container
is a security boundary: the agent must not see the host's files, reach the LAN or host, or touch
other projects.

## Layout

```
bin/sand          the bash CLI entry point
lib/              bash modules loaded by bin/sand (lib/sh/ is POSIX sh)
cmd/sand/         Go entry point (the Go migration, see below)
internal/         Go packages: core, OS drivers, container adapters
image/            container images, firewall and in-container tools
scripts/          build, lint, test and release scripts (called by the Makefile)
tests/            bats, python and end-to-end tests, plus fake binaries for them
packaging/        rpm, deb, Arch and Windows packaging
```

Run `make help` for every development task.

## How to work

- Prefer clarity over cleverness. Boring, explicit code is better than clever reuse.
- Follow the patterns already in the codebase. Put new code where a reader would look for it first.
- Change only what the task needs. No drive-by reformatting, renames or refactors. If you spot a
  bug or a cleanup outside the task, mention it instead of fixing it.
- Don't add abstractions, helpers, options or config nobody asked for.
- Don't remove existing comments or TODOs unless asked.

Stop and ask a human when:

- a new directory, layer or architectural concept seems necessary
- a change would break one of the rules in this file
- the intended behaviour is unclear
- the change would affect unrelated code paths

## Readable code

Code is read far more often than it is written. Don't compress it.

- One statement per line. Don't chain several steps with `&&`, `||` and `;` onto one line just to
  save space.
- In bash, use a real `if` block instead of `cond || { echo ...; exit 1; }` when there is more
  than one thing to do.
- Break long pipelines and long argument lists over several lines, one stage or group per line.
- Keep new lines under about 100 characters.
- Use blank lines to separate the logical steps of a function.
- No one-line function bodies. `func newDriver() platform.Driver { return linux.New() }` is
  written over three lines.
- Table-driven tests use named fields, one per line (`name:`, `want:`), not positional rows.
  Don't give a field a special value like `""` meaning "expect an error": put failure cases in
  their own test.
- Give variables and functions full, descriptive names. Avoid one- and two-letter names outside
  short loops.
- Makefile recipes stay short. Anything longer than a line or two belongs in a script under
  `scripts/`.
- In Go, use early returns, small functions with one job, and errors wrapped with context
  (`fmt.Errorf("reading settings: %w", err)`).

## Comments

The code should explain itself. Good names and small functions beat a comment. Most code needs
no comments at all.

- Don't comment what the code already says. `// Name of the OS` above a field called `Name`,
  or `// Validate reports every missing part` above `Validate()`, adds nothing.
- Don't write doc comments just because a type, field or function is exported.
- Don't put plans, history or issue numbers in comments ("transitional", "removed in phase 8",
  "grows phase by phase"). That belongs in the issue, the PR or the commit message.
- Don't leave empty `//` lines or long comment blocks at the top of a file, and don't add files
  that only hold a package comment (`doc.go`).
- Keep a comment only if it says something the code can't: a constraint, a gotcha, the reason
  for an unusual choice. Then keep it to one or two lines.

If you feel a comment is needed to explain what a piece of code does, rename or restructure the
code first. For example, a `HandOff` field that needed "runs the bundled bash version, replacing
this process" became `ExecBash`, and a `Name` field that needed "name of the OS" became `OS`.

## Writing style

This applies to code comments, docs, help text, commit messages and PR descriptions.

- **No em dashes (—).** Use a comma, colon, parentheses, or two sentences instead. Don't use en
  dashes (–) as punctuation either.
- Write plain, short sentences in plain English.
- Help text and messages say what happened and what the user can do about it.
- Reference GitHub issues and PRs as a bare `#N`, not as a markdown link.

## Linting and checks

Nothing is finished until the checks pass. Run them before you call a task done:

```bash
make check          # shellcheck, bats and python tests, go vet/test/golangci-lint, boundary checks
make test-bin       # the CLI tests against the Go binary, when cmd/ or internal/ changed
make e2e OS=ubuntu  # when the image, firewall, VPN or container lifecycle changed
```

- Fix lint errors; don't silence them. Don't add new shellcheck exclusions, `//nolint`
  comments or `golangci-lint` config changes to get a check to pass.
- Don't skip, delete or weaken tests to make them pass.
- Go code must be `gofmt`-formatted.

## Go migration

sand is being ported from bash to Go (issue #8, phases #9 to #17). Until a command is ported,
the Go binary hands it to `bin/sand`.

- `internal/core` is OS-agnostic. OS-specific code goes in a driver under `internal/drivers/`.
  The core never imports a driver.
- Containers are only reached through `internal/containers`. Only
  `internal/containers/docker` may import the Docker SDK.
- These boundaries are enforced by `depguard` in `.golangci.yml` and by `scripts/go-checks.sh`.
  Don't loosen them; ask if a change seems to need it.
- Each phase is on its own branch, `migration/phase-N`, created from the previous phase's
  branch (phase 0 from `main`).

## The sandbox boundary

Be extra careful with anything that could weaken isolation: the firewall, the VPN and its kill
switch, mounts and volumes, import/export bundles, the installer and self-update, and release
signing. When you change one of these, say what could leak or break and how you checked it
doesn't. Never trust data from a bundle or from inside a container.

## Docs and changelog

- Add a line under "Unreleased" in `CHANGELOG.md` for every user-facing change, written for
  users.
- Update `README.md` and the command's `--help` text when a command, flag or behaviour changes.
- Call out breaking changes (removed flags, new exit codes, changed output).

## Commits and pull requests

- Small changes are committed straight to `main`. Go migration work goes through one PR per
  phase into the release branch (currently `release/0.4.0`).
- Commit messages: a short imperative subject line, then a body explaining why if it isn't
  obvious.
- Don't add AI co-author trailers to commits.
- PRs use the template in `.github/pull_request_template.md`.
