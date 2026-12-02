# Development tasks for sand-cli. The tool itself is bin/sand: run `bin/sand help`.
# Targets with a `## description` line are listed by `make help`, grouped by the `##@` headings.
SHELL := /bin/bash
.DEFAULT_GOAL := help
VERSION := $(shell cat VERSION 2>/dev/null || echo 0.0.0-dev)
BIN_DIR ?= $(HOME)/.local/bin

.PHONY: help dev-install dev-uninstall icons

help: ## show this help
	@c=$$([ -t 1 ] && [ -z "$$NO_COLOR" ] && echo 1 || echo 0); awk -v c=$$c 'BEGIN {FS = ":.*## "; c = c + 0} \
	  /^##@ / { printf "\n%s%s%s\n", (c ? "\033[1m" : ""), substr($$0, 5), (c ? "\033[0m" : ""); next } \
	  /^[a-zA-Z0-9_-]+:.*## / { printf "  %-16s %s\n", $$1, $$2 }' $(MAKEFILE_LIST) \
	| { printf 'sand-cli development  (v%s)     usage: make <target> [VAR=value]\n' "$(VERSION)"; cat; }

##@ Setup
dev-install: ## link ~/.local/bin/sand to this checkout, edits take effect at once   BIN_DIR=dir
	@mkdir -p "$(BIN_DIR)" && ln -sfn "$(CURDIR)/bin/sand" "$(BIN_DIR)/sand"
	@echo "linked $(BIN_DIR)/sand -> $(CURDIR)/bin/sand"
	@case ":$$PATH:" in *":$(BIN_DIR):"*) ;; *) echo "! $(BIN_DIR) is not on your PATH";; esac

dev-uninstall: ## remove that link
	@[ "$$(readlink "$(BIN_DIR)/sand")" = "$(CURDIR)/bin/sand" ] && rm -f "$(BIN_DIR)/sand" && echo "removed $(BIN_DIR)/sand" || echo "$(BIN_DIR)/sand is not a link to this checkout"

##@ Assets
icons: ## regenerate icon sizes and sand.ico from assets/sand-512.png (needs ImageMagick)
	@for s in 16 32 64 128 256; do magick assets/sand-512.png -resize $${s}x$${s} assets/sand-$$s.png; done
	@magick assets/sand-512.png -define icon:auto-resize=256,128,64,48,32,16 assets/sand.ico
	@echo "icons written to assets/"
