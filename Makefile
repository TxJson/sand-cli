# Development tasks for sand-cli. The tool itself is bin/sand: run `bin/sand help`.
# Targets with a `## description` line are listed by `make help`, grouped by the `##@` headings.
SHELL := /bin/bash
.DEFAULT_GOAL := help
VERSION := $(shell cat VERSION 2>/dev/null || echo 0.0.0-dev)
BIN_DIR ?= $(HOME)/.local/bin

.PHONY: help dev-install dev-uninstall icons lint test check build go-check test-bin images e2e dist version bump clean packages release-key

help: ## show this help
	@c=$$([ -t 1 ] && [ -z "$$NO_COLOR" ] && echo 1 || echo 0); awk -v c=$$c 'BEGIN {FS = ":.*## "; c = c + 0} \
	  /^##@ / { printf "\n%s%s%s\n", (c ? "\033[1m" : ""), substr($$0, 5), (c ? "\033[0m" : ""); next } \
	  /^[a-zA-Z0-9_-]+:.*## / { printf "  %-16s %s\n", $$1, $$2 }' $(MAKEFILE_LIST) \
	| { printf 'sand-cli development  (v%s)     usage: make <target> [VAR=value]\n' "$(VERSION)"; cat; }

##@ Setup
dev-install: build ## link ~/.local/bin/sand to this checkout's Go binary (it runs bin/sand: bash edits apply at once)   BIN_DIR=dir
	@mkdir -p "$(BIN_DIR)" && ln -sfn "$(CURDIR)/build/sand" "$(BIN_DIR)/sand"
	@echo "linked $(BIN_DIR)/sand -> $(CURDIR)/build/sand"
	@case ":$$PATH:" in *":$(BIN_DIR):"*) ;; *) echo "! $(BIN_DIR) is not on your PATH";; esac

dev-uninstall: ## remove that link
	@l="$$(readlink "$(BIN_DIR)/sand")"; [ "$$l" = "$(CURDIR)/build/sand" ] || [ "$$l" = "$(CURDIR)/bin/sand" ] && rm -f "$(BIN_DIR)/sand" && echo "removed $(BIN_DIR)/sand" || echo "$(BIN_DIR)/sand is not a link to this checkout"

##@ Assets
icons: ## regenerate icon sizes and sand.ico from assets/sand-512.png (needs ImageMagick)
	@for s in 16 32 64 128 256; do magick assets/sand-512.png -resize $${s}x$${s} assets/sand-$$s.png; done
	@magick assets/sand-512.png -define icon:auto-resize=256,128,64,48,32,16 assets/sand.ico
	@echo "icons written to assets/"

##@ Quality
lint: ## shellcheck every script (local shellcheck or its container)
	@scripts/lint.sh

test: ## unit, installer and terminal UI tests (bats + python)
	@scripts/test.sh

check: lint test go-check ## everything CI runs except the image builds

##@ Go CLI (migration, issue #8)
build: ## build the Go binary into build/sand (for now it hands every command to bin/sand)
	@CGO_ENABLED=0 go build -trimpath -o build/sand ./cmd/sand && echo "built build/sand"

go-check: ## go vet, go test, golangci-lint, and the driver and import boundary checks
	@scripts/go-checks.sh

test-bin: build ## run tests/cli.bats against the Go binary instead of bin/sand
	@SAND_BIN=build/sand scripts/test.sh tests/cli.bats

##@ Images & end-to-end
images: ## build images   OS=<distro id or image> (default: every distro in image/distros.conf)
	@for d in $(or $(OS),$$(grep -v '^\s*\(#\|$$\)' image/distros.conf | cut -d'|' -f1 | xargs)); do \
	  echo "==> $$d"; bin/sand build "$$d" || exit 1; done

e2e: ## build, create, check network rules, destroy   OS=<distro id or image> (default ubuntu)
	@tests/e2e.sh $(or $(OS),ubuntu)

##@ Release
dist: ## tarball + installer (with release key) + SHA256SUMS into dist/
	@scripts/dist.sh

packages: ## rpm, deb, Arch and Windows installer into dist/ (after make dist)
	@scripts/packages.sh

release-key: ## create the release signing key once (public half to keys/), or RENEW=1 to extend it
	@scripts/release-key.sh $(if $(RENEW),--renew)

version: ## current VERSION, latest tag, and whether the release workflow would publish
	@latest="$$(git tag -l 'v*' | sort -V | tail -1)"; echo "VERSION: $(VERSION)   latest tag: $${latest:-none}"; \
	if git rev-parse -q --verify "refs/tags/v$(VERSION)" >/dev/null; then echo "v$(VERSION) already exists: bump VERSION to release"; \
	else echo "the release workflow would publish v$(VERSION)"; fi

bump: ## bump VERSION and add a CHANGELOG heading   PART=patch|minor|major
	@IFS=. read -r ma mi pa <<<"$(VERSION)"; case "$(or $(PART),patch)" in \
	  major) ma=$$((ma+1)); mi=0; pa=0;; minor) mi=$$((mi+1)); pa=0;; patch) pa=$$((pa+1));; \
	  *) echo "PART must be patch, minor or major" >&2; exit 1;; esac; \
	new="$$ma.$$mi.$$pa"; echo "$$new" > VERSION; \
	{ printf '## v%s (unreleased)\n\n- \n\n' "$$new"; [ ! -f CHANGELOG.md ] || cat CHANGELOG.md; } > CHANGELOG.md.tmp && mv CHANGELOG.md.tmp CHANGELOG.md; \
	echo "VERSION $(VERSION) -> $$new (fill in CHANGELOG.md, commit, then run the Release workflow)"

##@ Housekeeping
clean: ## remove dist/, build/ and test temp files
	@rm -rf dist build .test-tmp && echo "cleaned"
