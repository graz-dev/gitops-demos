SHELL := /bin/bash
VARIANT ?= render

.PHONY: help up demo-1 demo-2 demo-2-appset demo-3 demo-kargo reset-kargo login status down

help:          ## List the commands
	@grep -E '^[a-z0-9-]+:.*## ' Makefile | sed 's/:.*## /\t/'

up:            ## Create the cluster and install everything
	@platform/up.sh

demo-1:        ## Solution 1: multiple sources
	@demo/demo-1.sh

demo-2:        ## Solution 2: inline values, App of Apps
	@demo/demo-2.sh app-of-apps

demo-2-appset: ## Solution 2: inline values, ApplicationSet
	@demo/demo-2.sh appset

demo-3:        ## Solution 3: umbrella chart
	@demo/demo-3.sh

demo-kargo:    ## Kargo promotion (VARIANT=render or update-version)
	@demo/demo-kargo.sh $(VARIANT)

reset-kargo:   ## Undo demo-kargo so you can run it again
	@demo/reset-kargo.sh

login:         ## Log the argocd and kargo CLIs in again
	@platform/login.sh

status:        ## URLs and component health
	@platform/status.sh

down:          ## Delete the cluster
	@platform/down.sh
