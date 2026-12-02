# sandlåda: isolated containers for AI coding agents (one per project).
# NAME can be omitted when only one container exists. See `make help`.
SHELL := /bin/bash
SANDLADA := ./sandlada
# Only honour NAME when given on the make command line (WSL exports NAME=<hostname>)
SANDLADA_INSTANCE := $(if $(filter command line,$(origin NAME)),$(NAME))
export SANDLADA_INSTANCE

.DEFAULT_GOAL := help
.PHONY: code help setup list status up down shell tui ports cp-in cp-out update firewall vpn vpn-logs vpn-ping \
        rebuild wipe destroy build logs export import

help:            ## Show commands
	@$(SANDLADA) help

setup:           ## Create or reconfigure a container (interactive)
	@$(SANDLADA) setup

list status:     ## List all containers
	@$(SANDLADA) list

up:              ## Start a container (VPN + firewall first)
	@$(SANDLADA) up

down:            ## Stop a container and its VPN gateway
	@$(SANDLADA) down

shell:           ## Open a bash shell inside
	@$(SANDLADA) shell

tui:             ## Open the zellij dashboard (agent launcher, shell, monitor)
	@$(SANDLADA) tui

code:            ## Open VSCodium on this computer, connected to the container: make code [DIR=work/app]
	@$(SANDLADA) code $(DIR)

ports:           ## Show browser URLs for published ports
	@$(SANDLADA) ports

cp-in:           ## Copy host → container: make cp-in SRC=~/code/app [DEST=work]
	@$(SANDLADA) cp-in "$(SRC)" "$(or $(DEST),work)"

cp-out:          ## Copy container → host: make cp-out SRC=work/app [DEST=.]
	@$(SANDLADA) cp-out "$(SRC)" "$(or $(DEST),.)"

update:          ## Update agents and mise tools
	@$(SANDLADA) update

firewall:        ## Re-apply firewall (refresh strict allowlist)
	@$(SANDLADA) firewall

vpn:             ## VPN status and exit location
	@$(SANDLADA) vpn

vpn-logs:        ## Follow VPN gateway logs
	@$(SANDLADA) vpn-logs

vpn-ping:        ## Ping through the VPN tunnel: make vpn-ping [HOST=1.1.1.1]
	@$(SANDLADA) vpn-ping $(HOST)

logs:            ## Follow container logs
	@$(SANDLADA) logs

rebuild:         ## Rebuild image from scratch and recreate container (home kept)
	@$(SANDLADA) rebuild

wipe:            ## DELETE everything in a container and recreate it fresh
	@$(SANDLADA) wipe

destroy:         ## DELETE a container, its home volume and settings
	@$(SANDLADA) destroy

export:          ## Save a container as a portable bundle: make export [NAME=x] [FILE=out.sandlada]
	@$(SANDLADA) export $(FILE)

import:          ## Recreate a container from a bundle: make import FILE=x.sandlada [NAME=new]
	@$(SANDLADA) import "$(FILE)"

build:           ## Pre-build an image: make build OS=ubuntu|debian|fedora|arch
	@OS_OVERRIDE="$(OS)" $(SANDLADA) build
