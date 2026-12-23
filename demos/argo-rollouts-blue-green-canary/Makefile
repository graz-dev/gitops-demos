SHELL := /bin/bash
APP ?= checkout

.PHONY: help up demo-blue-green demo-canary demo-canary-rollback promote revert login status down

help:                 ## List the commands
	@grep -E '^[a-z0-9-]+:.*## ' Makefile | sed 's/:.*## /\t/'

up:                   ## Create the cluster and install everything
	@platform/up.sh

demo-blue-green:      ## Release checkout 7.1.0 to the preview Service and wait for promotion
	@demo/demo-blue-green.sh

demo-canary:          ## Release pricing 7.1.0 step by step (about 15 minutes)
	@demo/demo-canary.sh

demo-canary-rollback: ## Release a faulty pricing 7.1.0 and watch the analysis abort it
	@demo/demo-canary-rollback.sh

promote:              ## Promote the paused rollout (APP=checkout or APP=pricing)
	@demo/promote.sh $(APP)

revert:               ## Revert the faulty pricing commit in Git
	@demo/revert.sh

login:                ## Log the argocd CLI in again
	@platform/login.sh

status:               ## URLs and the state of the apps
	@platform/status.sh

down:                 ## Delete the cluster
	@platform/down.sh
